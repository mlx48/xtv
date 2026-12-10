import AppKit
import CMpv
import Foundation

/// 进程内 libmpv 引擎：mpv_handle + 事件线程 + 渲染上下文。
/// 与旧的「外部 mpv 进程 + JSON IPC」并存，由 `isActive` 决定当前走哪条路。
final class MPVEmbedEngine {
    static let shared = MPVEmbedEngine()

    /// libmpv 是否可得（app 内置优先，其次 Homebrew）
    static var supported: Bool {
        let fm = FileManager.default
        if let r = Bundle.main.resourceURL?.path,
           fm.fileExists(atPath: r + "/lib/libmpv.dylib") { return true }
        return fm.fileExists(atPath: "/opt/homebrew/lib/libmpv.dylib")
            || fm.fileExists(atPath: "/usr/local/lib/libmpv.dylib")
    }

    static var danmakuHidden: Bool {
        UserDefaults.standard.object(forKey: "xtv.dmHidden") as? Bool ?? false
    }

    static var logPath: String {
        (NSTemporaryDirectory() as NSString).appendingPathComponent("xtv-libmpv.log")
    }

    private(set) var handle: OpaquePointer?
    private(set) var isActive = false
    private var eventThread: Thread?
    private var running = false
    private weak var glView: MPVGLView?

    /// 事件线程写、主线程读，用锁包一层避免撕裂
    private let stateLock = NSLock()
    private var _pos: Double = 0
    private var _duration: Double = 0
    private var _eof = false
    private var _lastURL = ""

    var pos: Double { stateLock.lock(); defer { stateLock.unlock() }; return _pos }
    var duration: Double { stateLock.lock(); defer { stateLock.unlock() }; return _duration }
    var eof: Bool { stateLock.lock(); defer { stateLock.unlock() }; return _eof }
    var lastURL: String { stateLock.lock(); defer { stateLock.unlock() }; return _lastURL }

    /// 换文件完成后回调（主线程）
    var onFileLoaded: (() -> Void)?
    /// 播放结束（主线程）
    var onPlaybackEnded: ((String) -> Void)?

    // MARK: 生命周期

    /// 在主线程调用；`view` 提供 GL 上下文，渲染上下文由 view 创建
    @MainActor
    func activate(view: MPVGLView) -> Bool {
        if isActive, let h = handle {
            glView = view
            view.attach(handle: h)
            return true
        }
        guard let h = mpv_create() else { return false }
        handle = h
        glView = view
        try? FileManager.default.removeItem(atPath: Self.logPath)
        let options: [(String, String)] = [
            ("vo", "libmpv"),
            ("gpu-api", "opengl"),
            ("hwdec", "auto-safe"),
            ("osc", "no"),
            ("config", "no"),
            ("idle", "yes"),
            ("keep-open", "yes"),
            ("input-default-bindings", "no"),
            ("input-cursor", "no"),
            ("input-vo-keyboard", "no"),
            ("ytdl", "no"),
            ("keepaspect", "yes"),
            // NSOpenGLView 只能出 SDR：先保证 HDR 片源不崩且颜色正确
            ("target-trc", "srgb"),
            ("target-prim", "bt.709"),
            ("tone-mapping", "auto"),
            ("hdr-compute-peak", "yes"),
            ("dither-depth", "auto"),
            ("msg-level", "all=info"),
            ("log-file", Self.logPath)
        ]
        for (k, v) in options { mpv_set_option_string(h, k, v) }

        guard mpv_initialize(h) >= 0 else {
            mpv_terminate_destroy(h)
            handle = nil
            return false
        }
        mpv_observe_property(h, 1, "time-pos", MPV_FORMAT_DOUBLE)
        mpv_observe_property(h, 2, "duration", MPV_FORMAT_DOUBLE)

        running = true
        let t = Thread { [weak self] in self?.eventLoop() }
        t.name = "xtv-mpv-events"
        t.qualityOfService = .userInitiated
        t.start()
        eventThread = t

        view.attach(handle: h)
        isActive = true
        return true
    }

    private func eventLoop() {
        guard let h = handle else { return }
        while running {
            guard let ev = mpv_wait_event(h, 0.2) else { continue }
            let id = ev.pointee.event_id.rawValue
            switch id {
            case 1:                      // MPV_EVENT_SHUTDOWN
                running = false
            case 8:                      // MPV_EVENT_FILE_LOADED
                stateLock.lock(); _eof = false; stateLock.unlock()
                DispatchQueue.main.async { self.onFileLoaded?() }
            case 7:                      // MPV_EVENT_END_FILE
                stateLock.lock(); _eof = true; stateLock.unlock()
                DispatchQueue.main.async { self.onPlaybackEnded?("") }
            case 22:                     // MPV_EVENT_PROPERTY_CHANGE
                guard let raw = ev.pointee.data else { break }
                let p = raw.assumingMemoryBound(to: mpv_event_property.self).pointee
                guard let namePtr = p.name, p.format.rawValue == 5, let dataPtr = p.data else { break }
                let name = String(cString: namePtr)
                let v = dataPtr.assumingMemoryBound(to: Double.self).pointee
                stateLock.lock()
                if name == "time-pos" { _pos = v } else if name == "duration" { _duration = v }
                stateLock.unlock()
            default:
                break
            }
        }
    }

    /// 只停这一集，保留 mpv 实例（切集、换线路都走这里）
    func stopPlayback() {
        guard let h = handle else { return }
        mpv_command_string(h, "stop")
        stateLock.lock(); _pos = 0; _eof = false; stateLock.unlock()
    }

    /// 彻底销毁。顺序（Monica 复核）：① GL 当前态下释放 render ctx ② 停事件线程 ③ terminate_destroy
    /// 必须在主线程调用；关窗即调用，不做跨窗口复用。
    @MainActor
    func shutdown() {
        guard isActive || handle != nil else { return }
        glView?.teardown()
        glView = nil
        running = false
        if let h = handle {
            mpv_wakeup(h)
            // 等事件线程退出再销毁句柄：线程还在读事件时销毁会崩
            let deadline = Date().addingTimeInterval(1.0)
            while eventThread?.isExecuting == true, Date() < deadline {
                usleep(20_000)
            }
            mpv_terminate_destroy(h)
        }
        eventThread = nil
        handle = nil
        isActive = false
        onFileLoaded = nil
        onPlaybackEnded = nil
    }

    // MARK: 命令与属性

    private static func quote(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    @discardableResult
    func command(_ line: String) -> Int32 {
        guard let h = handle else { return -1 }
        return mpv_command_string(h, line)
    }

    /// 数组形式命令（和旧 IPC 调用点保持一致），内部转成命令行
    @discardableResult
    func command(_ args: [String]) -> Bool {
        guard !args.isEmpty else { return false }
        let line = args.map { Self.quote($0) }.joined(separator: " ")
        return command(line) >= 0
    }

    func setProperty(_ key: String, _ value: String) {
        guard let h = handle else { return }
        mpv_set_property_string(h, key, value)
    }

    func getString(_ key: String) -> String? {
        guard let h = handle else { return nil }
        guard let p = mpv_get_property_string(h, key) else { return nil }
        defer { mpv_free(p) }
        return String(cString: p)
    }

    func getDouble(_ key: String) -> Double? {
        guard let h = handle else { return nil }
        var v: Double = 0
        let rc = mpv_get_property(h, key, MPV_FORMAT_DOUBLE, &v)
        return rc >= 0 ? v : nil
    }

    /// 任意属性 → JSON 对象（复用旧的 IPC 解析逻辑）
    func getJSON(_ key: String) -> Any? {
        guard let h = handle, let c = ext_mpv_get_json(h, key) else { return nil }
        defer { ext_mpv_free_json(c) }
        let s = String(cString: c)
        guard let d = s.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: d, options: [.fragmentsAllowed])
    }

    // MARK: 播放

    func play(url: String, title: String, headers: [String: String], startAt: Double = 0, subFile: String? = nil) {
        guard isActive else { return }
        var fields: [String] = ["User-Agent: \(headers["User-Agent"] ?? Net.ua)"]
        if let r = headers["Referer"] { fields.append("Referer: \(r)") }
        if let o = headers["Origin"] { fields.append("Origin: \(o)") }
        setProperty("http-header-fields", fields.joined(separator: ","))
        setProperty("force-media-title", title)
        setProperty("start", startAt > 1 ? String(Int(startAt)) : "0")
        setProperty("sub-visibility", Self.danmakuHidden ? "no" : "yes")
        stateLock.lock(); _lastURL = url; _pos = 0; _duration = 0; _eof = false; stateLock.unlock()
        let rc = command("loadfile \(Self.quote(url)) replace")
        LogStore.shared.info("内核", title, "内嵌 libmpv loadfile rc=\(rc)")
        if let sub = subFile, FileManager.default.fileExists(atPath: sub) {
            addSubtitle(sub)
        }
    }

    /// 挂载外挂字幕/弹幕，返回是否成功
    @discardableResult
    func addSubtitle(_ path: String) -> Bool {
        guard isActive else { return false }
        let rc = command("sub-add \(Self.quote(path)) select")
        return rc >= 0
    }

    // MARK: 播放信息（对应旧的 fetchInfo）

    func fetchInfo() -> MPVInfo {
        var info = MPVInfo()
        if let arr = getJSON("track-list") as? [[String: Any]] {
            for t in arr {
                let type = t["type"] as? String ?? ""
                let track = MPVTrack(
                    id: t["id"] as? Int ?? 0,
                    type: type,
                    lang: t["lang"] as? String ?? "",
                    title: t["title"] as? String ?? "",
                    codec: t["codec"] as? String ?? "",
                    selected: t["selected"] as? Bool ?? false)
                info.tracks.append(track)
                if type == "video" && track.selected { info.videoCodec = track.codec }
            }
        }
        if let d = getDouble("video-bitrate") { info.videoBitrate = d }
        else if let d = getDouble("packet-video-bitrate") { info.videoBitrate = d }
        if let d = getDouble("audio-bitrate") { info.audioBitrate = d }
        else if let d = getDouble("packet-audio-bitrate") { info.audioBitrate = d }
        if let d = getDouble("cache-speed") { info.cacheSpeed = d }
        if let v = getJSON("video-params") as? [String: Any] {
            info.videoWidth = v["w"] as? Int ?? 0
            info.videoHeight = v["h"] as? Int ?? 0
            let gamma = v["gamma"] as? String ?? ""
            let prim = v["primaries"] as? String ?? ""
            let peak = v["sig-peak"] as? Double ?? 0
            if gamma == "pq" && prim.contains("2020") {
                info.hdr = peak > 0 ? "HDR10 · \(Int(peak))nit" : "HDR10"
            } else if gamma == "hlg" {
                info.hdr = "HLG"
            } else {
                info.hdr = "SDR"
            }
        }
        return info
    }

    /// 是否已经出画面（读日志里的 VO 行）
    var started: Bool {
        guard let t = try? String(contentsOfFile: Self.logPath, encoding: .utf8) else { return false }
        if t.contains("Exiting...") { return false }
        return t.contains("VO: [")
    }

    var logTail: String {
        guard let t = try? String(contentsOfFile: Self.logPath, encoding: .utf8) else { return "" }
        let bad = t.split(separator: "\n").filter { $0.contains("[e]") }
        var seen = Set<String>()
        let uniq = bad.filter { seen.insert(String($0.drop(while: { $0 != "]" }))).inserted }
        return uniq.suffix(3).map { line -> String in
            if let r = line.range(of: "][e]") { return String(line[r.upperBound...]) }
            return String(line)
        }.joined(separator: "\n")
    }
}

// MARK: - 渲染视图

final class MPVGLView: NSOpenGLView {
    private var renderCtx: OpaquePointer?
    private var wake: DispatchSourceUserDataAdd?
    private var needsRedraw = true
    private let lock = NSLock()

    override init(frame frameRect: NSRect) {
        let attrs: [NSOpenGLPixelFormatAttribute] = [
            NSOpenGLPixelFormatAttribute(NSOpenGLPFAOpenGLProfile),
            NSOpenGLPixelFormatAttribute(NSOpenGLProfileVersion3_2Core),
            NSOpenGLPixelFormatAttribute(NSOpenGLPFAColorSize), 24,
            NSOpenGLPixelFormatAttribute(NSOpenGLPFAAlphaSize), 8,
            NSOpenGLPixelFormatAttribute(NSOpenGLPFADoubleBuffer),
            NSOpenGLPixelFormatAttribute(NSOpenGLPFAAccelerated),
            0
        ]
        let pf = NSOpenGLPixelFormat(attributes: attrs)!
        super.init(frame: frameRect, pixelFormat: pf)!
        wantsBestResolutionOpenGLSurface = true
        // 不设 wantsLayer：NSOpenGLView 加了图层会出现黑屏/闪烁
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { true }

    // MARK: 鼠标移动：晃一下就把顶部胶囊条叫出来
    private var moveTracker: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = moveTracker { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds,
                               options: [.mouseMoved, .mouseEnteredAndExited,
                                         .activeInKeyWindow, .inVisibleRect],
                               owner: self, userInfo: nil)
        addTrackingArea(t)
        moveTracker = t
    }

    override func mouseMoved(with event: NSEvent) {
        PlayerWindow.shared.wakeOverlay()
    }

    override func mouseEntered(with event: NSEvent) {
        PlayerWindow.shared.wakeOverlay()
    }

    // MARK: 鼠标：单击抢回键盘焦点，双击切全屏
    override func mouseDown(with event: NSEvent) {
        PlayerWindow.shared.wakeOverlay()
        window?.makeFirstResponder(self)
        if event.clickCount == 2 {
            window?.toggleFullScreen(nil)
            return
        }
        super.mouseDown(with: event)
    }

    // MARK: 键盘：空格播放/暂停，←→ 快退快进（按住 Shift 一次 60 秒），
    // ↑↓ 音量，F 全屏，M 静音，D 弹幕开关
    override func keyDown(with event: NSEvent) {
        let shift = event.modifierFlags.contains(.shift)
        let e = MPVEmbedEngine.shared
        switch event.keyCode {
        case 49:                                    // space
            PlayerWindow.shared.togglePlayPause()
        case 123:                                   // ←
            PlayerWindow.shared.skip(by: shift ? -60 : -10)
        case 124:                                   // →
            PlayerWindow.shared.skip(by: shift ? 60 : 10)
        case 126:                                   // ↑
            let v = min((e.getDouble("volume") ?? 100) + 5, 130)
            e.setProperty("volume", String(Int(v.rounded())))
        case 125:                                   // ↓
            let v = max((e.getDouble("volume") ?? 100) - 5, 0)
            e.setProperty("volume", String(Int(v.rounded())))
        case 3:                                     // F
            window?.toggleFullScreen(nil)
        case 46:                                    // M
            e.command("cycle mute")
        case 2:                                     // D
            PlayerWindow.shared.toggleDanmakuVisible()
        default:
            super.keyDown(with: event)
        }
    }

    /// 由引擎在主线程调用：mpv 已 init 完成，可以用当前上下文建渲染上下文
    @MainActor
    func attach(handle: OpaquePointer) {
        guard renderCtx == nil else { return }
        openGLContext?.makeCurrentContext()
        renderCtx = ext_mpv_render_init(handle)
        guard let r = renderCtx else {
            LogStore.shared.error("内核", "内嵌", "mpv_render_context 创建失败")
            return
        }
        let src = DispatchSource.makeUserDataAddSource(queue: DispatchQueue(label: "xtv.mpv.wake"))
        src.setEventHandler { [weak self] in
            guard let self else { return }
            self.lock.lock(); self.needsRedraw = true; self.lock.unlock()
            DispatchQueue.main.async { self.needsDisplay = true }
        }
        src.resume()
        wake = src
        let opaque = Unmanaged.passUnretained(self).toOpaque()
        mpv_render_context_set_update_callback(r, { ctx in
            guard let ctx else { return }
            let view = Unmanaged<MPVGLView>.fromOpaque(ctx).takeUnretainedValue()
            view.wake?.add(data: 1)
        }, opaque)
        LogStore.shared.info("内核", "内嵌", "mpv_render_context 就绪")
    }

    override func reshape() {
        super.reshape()
        if let c = openGLContext, let obj = c.cglContextObj {
            CGLLockContext(obj)
            c.update()
            CGLUnlockContext(obj)
        }
        lock.lock(); needsRedraw = true; lock.unlock()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = openGLContext, let r = renderCtx, let cgl = ctx.cglContextObj else { return }
        ctx.makeCurrentContext()
        CGLLockContext(cgl)
        // Monica 复核：draw 里不做二次判断。双缓冲后备缓冲 swap 后内容未定义，
        // 遮挡/移动/浮层变化引发的 expose 也要真渲染，跳过的结果就是黑屏或残帧。
        let _ = mpv_render_context_update(r)   // 消费 FRAME 标志，保持 mpv 内部状态一致
        let bp = convertToBacking(bounds)
        _ = ext_mpv_render(r, 0, Int32(max(1, bp.width)), Int32(max(1, bp.height)))
        ctx.flushBuffer()
        mpv_render_context_report_swap(r)
        lock.lock(); needsRedraw = false; lock.unlock()
        CGLUnlockContext(cgl)
    }

    /// 主线程显式释放 GL 侧资源（必须早于 mpv_terminate_destroy）
    @MainActor
    func teardown() {
        guard let r = renderCtx else { return }
        openGLContext?.makeCurrentContext()
        if let cgl = openGLContext?.cglContextObj { CGLLockContext(cgl) }
        mpv_render_context_set_update_callback(r, nil, nil)
        mpv_render_context_free(r)
        if let cgl = openGLContext?.cglContextObj { CGLUnlockContext(cgl) }
        renderCtx = nil
        wake?.cancel()
        wake = nil
    }
}