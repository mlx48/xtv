import AppKit
import AVKit
import AVFoundation
import SwiftUI

// MARK: - 播放内核选择

enum PlayerEngine: String, CaseIterable, Identifiable {
    case auto, system, mpv, aether
    var id: String { rawValue }
    var label: String {
        switch self {
        case .auto: return "自动"
        case .system: return "系统内核（AVFoundation）"
        case .mpv: return "mpv 内核（MKV/AVI/全能）"
        case .aether: return "AetherEngine（双层杜比视界 / Atmos）"
        }
    }
    var short: String {
        switch self {
        case .auto: return "自动"
        case .system: return "系统"
        case .mpv: return "mpv"
        case .aether: return "Aether·杜比"
        }
    }
}

// MARK: - 外部播放器

struct ExternalPlayer: Identifiable, Hashable {
    let id: String
    let name: String
    let bundleID: String
    var appURL: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) }
    var installed: Bool { appURL != nil }

    static let known: [ExternalPlayer] = [
        .init(id: "vlc", name: "VLC", bundleID: "org.videolan.vlc"),
        .init(id: "iina", name: "IINA", bundleID: "com.colliderli.iina"),
        .init(id: "infuse", name: "Infuse", bundleID: "com.firecore.infuse"),
        .init(id: "movist", name: "Movist Pro", bundleID: "com.movist.MovistPro"),
        .init(id: "quicktime", name: "QuickTime", bundleID: "com.apple.QuickTimePlayerX")
    ]

    static var installedList: [ExternalPlayer] { known.filter { $0.installed } }

    /// 用指定播放器打开地址；能透传请求头时一并带上
    func open(url: String, headers: [String: String]) {
        guard let appURL = appURL else { return }
        let ua = headers["User-Agent"] ?? Net.ua
        let referer = headers["Referer"]

        switch id {
        case "vlc":
            let bin = appURL.appendingPathComponent("Contents/MacOS/VLC")
            if FileManager.default.isExecutableFile(atPath: bin.path) {
                let p = Process()
                p.executableURL = bin
                var a = ["--http-user-agent=\(ua)", "--no-video-title-show"]
                if let r = referer { a.append("--http-referrer=\(r)") }
                a.append(url)
                p.arguments = a
                try? p.run()
                return
            }
        case "iina":
            let bin = appURL.appendingPathComponent("Contents/MacOS/IINA")
            if FileManager.default.isExecutableFile(atPath: bin.path) {
                let p = Process()
                p.executableURL = bin
                var fields = ["User-Agent: \(ua)"]
                if let r = referer { fields.append("Referer: \(r)") }
                p.arguments = ["--no-stdin", "--mpv-http-header-fields=\(fields.joined(separator: ","))", url]
                try? p.run()
                return
            }
        default:
            break
        }

        // 其余播放器：交给系统按 URL 打开
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        NSWorkspace.shared.open([URL(string: url)!], withApplicationAt: appURL, configuration: cfg)
    }
}

// MARK: - 播放实时信息

struct MPVTrack: Identifiable {
    let id: Int
    let type: String      // video / audio / sub
    let lang: String
    let title: String
    let codec: String
    let selected: Bool
}

struct MPVInfo {
    var videoBitrate: Double = 0
    var audioBitrate: Double = 0
    var cacheSpeed: Double = 0
    var videoWidth: Int = 0
    var videoHeight: Int = 0
    var videoCodec: String = ""
    var hdr: String = "—"
    var tracks: [MPVTrack] = []

    var audioTracks: [MPVTrack] { tracks.filter { $0.type == "audio" } }
    var subTracks: [MPVTrack] { tracks.filter { $0.type == "sub" } }
}

// MARK: - 内置 mpv 内核

final class MPVEngine {
    static let shared = MPVEngine()
    private var process: Process?
    var pid: Int32 {
        if MPVEmbedEngine.shared.isActive { return 1 }   // 内嵌模式：没有独立进程，用 1 当"活着"的哨兵
        return (process?.isRunning ?? false) ? (process?.processIdentifier ?? 0) : 0
    }
    /// 最近一次 mpv 退出码（-1 表示还没退出）
    private(set) var lastExit: Int32 = -1
    /// IPC 轮询到的播放进度 / 总时长（秒）
    private(set) var pos: Double = 0
    private(set) var duration: Double = 0
    private var pollTask: Task<Void, Never>?
    static var ipcPath: String {
        (NSTemporaryDirectory() as NSString).appendingPathComponent("xtv-mpv-ipc-\(ProcessInfo.processInfo.processIdentifier).sock")
    }
    /// 上一次退出是不是自然播完（End of file），用于自动连播
    var exitWasEOF: Bool {
        (try? String(contentsOfFile: Self.logPath, encoding: .utf8))?.contains("Exiting... (End of file)") ?? false
    }
    private(set) var lastURL: String = ""
    private static var _doviCache: (url: String, dovi: Bool, profile: String)?
    var onExit: ((Int32, String) -> Void)?
    /// mpv 自己的日志，出问题时能查到真实原因
    static var logPath: String {
        if MPVEmbedEngine.shared.isActive { return MPVEmbedEngine.logPath }
        return (NSTemporaryDirectory() as NSString).appendingPathComponent("xtv-mpv-\(ProcessInfo.processInfo.processIdentifier).log")
    }

    /// 可执行文件位置：优先 app 内，其次 brew（开发态）
    static func binaryURL() -> URL? {
        var candidates: [String] = []
        if let r = Bundle.main.resourceURL?.path { candidates.append(r + "/bin/mpv") }
        candidates.append("/opt/homebrew/bin/mpv")
        candidates.append("/usr/local/bin/mpv")
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    }

    static func libDir() -> String? {
        guard let r = Bundle.main.resourceURL?.path else { return nil }
        let d = r + "/lib"
        return FileManager.default.fileExists(atPath: d) ? d : nil
    }

    static var available: Bool { binaryURL() != nil }

    func play(url: String, title: String, headers: [String: String], startAt: Double = 0, subFile: String? = nil) throws {
        stop()
        try? FileManager.default.removeItem(atPath: Self.logPath)
        try? FileManager.default.removeItem(atPath: Self.ipcPath)
        pos = 0; duration = 0
        guard let bin = Self.binaryURL() else {
            throw NSError(domain: "xtv.mpv", code: 1, userInfo: [NSLocalizedDescriptionKey: "未找到 mpv 内核"])
        }
        let p = Process()
        p.executableURL = bin

        var args = [
            "--no-config",
            "--force-window=yes",
            "--autofit-larger=100%x100%",
            "--keep-open=no",
            "--osc=yes",
            "--title=\(title)",
            "--msg-level=all=v",
            "--log-file=\(Self.logPath)",
            "--input-ipc-server=\(Self.ipcPath)"
        ]
        if startAt > 1 { args.append("--start=\(Int(startAt))") }
        if let sub = subFile, FileManager.default.fileExists(atPath: sub) {
            args.append("--sub-file=\(sub)")
            args.append("--sub-auto=fuzzy")
        }
        var fields: [String] = []
        fields.append("User-Agent: \(headers["User-Agent"] ?? Net.ua)")
        if let r = headers["Referer"] { fields.append("Referer: \(r)") }
        if let o = headers["Origin"] { fields.append("Origin: \(o)") }
        args.append("--http-header-fields=\(fields.joined(separator: ","))")
        args.append(url)

        p.arguments = args
        var env = ProcessInfo.processInfo.environment
        if let lib = Self.libDir() { env["DYLD_FALLBACK_LIBRARY_PATH"] = lib }
        env["LC_ALL"] = "en_US.UTF-8"
        p.environment = env
        lastExit = -1
        p.terminationHandler = { [weak self] proc in
            let status = proc.terminationStatus
            DispatchQueue.main.async {
                guard let self, self.process === proc else { return }  // 已被新播放替换，忽略
                self.lastExit = status
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    guard self.process === proc else { return }
                    self.onExit?(status, Self.tailLog())
                }
            }
        }
        try p.run()
        process = p
        lastURL = url
        startPolling()
    }

    func stop() {
        pollTask?.cancel(); pollTask = nil
        if let p = process, p.isRunning {
            let pid = p.processIdentifier
            p.terminate()                       // SIGTERM：让 mpv 正常收窗口
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
                // 网络流卡在打开阶段时 SIGTERM 会拖，2 秒后强杀，避免留下孤儿窗口
                if kill(pid, 0) == 0 { kill(pid, SIGKILL) }
            }
        }
        process = nil
    }

    /// 启动时清理上一次运行遗留的 mpv（App 崩溃/强退时子进程不会被自动带走）
    static func killOrphans() {
        guard let bin = binaryURL()?.path else { return }
        let me = ProcessInfo.processInfo.processIdentifier
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        task.arguments = ["-f", bin]
        let pipe = Pipe(); task.standardOutput = pipe
        try? task.run(); task.waitUntilExit()
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        for line in out.split(separator: "\n") {
            guard let pid = Int32(line.trimmingCharacters(in: .whitespaces)), pid != me else { continue }
            // 本进程自己起的 mpv 用 xtv-mpv-ipc-<本进程pid>.sock，其余都是孤儿
            if let args = Self.args(of: pid), args.contains("xtv-mpv-ipc-\(me).sock") { continue }
            kill(pid, SIGKILL)
            LogStore.shared.info("播放", "", "清理遗留 mpv 进程 \(pid)")
        }
    }

    private static func args(of pid: Int32) -> String? {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/ps")
        task.arguments = ["-o", "args=", "-p", String(pid)]
        let pipe = Pipe(); task.standardOutput = pipe
        guard (try? task.run()) != nil else { return nil }
        task.waitUntilExit()
        return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)
    }

    /// 每 4 秒经 IPC 问一次进度，供历史续播使用
    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task.detached { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                guard let self, self.process?.isRunning == true else { return }
                if let v = Self.ipcQuery("time-pos"), v > 0 { self.pos = v }
                if let v = Self.ipcQuery("duration"), v > 0 { self.duration = v }
            }
        }
    }

    /// 向 mpv 的 Unix socket 发一条 get_property，返回数值
    static func ipcQuery(_ prop: String) -> Double? {
        if MPVEmbedEngine.shared.isActive { return MPVEmbedEngine.shared.getDouble(prop) }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let path = ipcPath
        guard path.utf8.count < 100 else { return nil }
        withUnsafeMutableBytes(of: &addr.sun_path) { dst in
            path.withCString { src in
                strncpy(dst.bindMemory(to: CChar.self).baseAddress!, src, 99)
            }
        }
        var tv = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        let rc = withUnsafePointer(to: &addr) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard rc == 0 else { return nil }
        let req = "{\"command\":[\"get_property\",\"\(prop)\"]}\n"
        req.withCString { _ = write(fd, $0, strlen($0)) }
        var buf = [CChar](repeating: 0, count: 512)
        let n = read(fd, &buf, 511)
        guard n > 0 else { return nil }
        buf[Int(n)] = 0
        let s = String(cString: buf)
        guard let d = s.data(using: .utf8),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
        if let v = o["data"] as? Double { return v }
        if let v = o["data"] as? Int { return Double(v) }
        return nil
    }

    /// 发 get_property，返回 data 原始 JSON 对象（字典/数组/标量均可，支持大响应）
    static func ipcGet(_ prop: String) -> Any? {
        if MPVEmbedEngine.shared.isActive { return MPVEmbedEngine.shared.getJSON(prop) }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let path = ipcPath
        guard path.utf8.count < 100 else { return nil }
        withUnsafeMutableBytes(of: &addr.sun_path) { dst in
            path.withCString { src in
                strncpy(dst.bindMemory(to: CChar.self).baseAddress!, src, 99)
            }
        }
        var tv = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        let rc = withUnsafePointer(to: &addr) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard rc == 0 else { return nil }
        let req = "{\"command\":[\"get_property\",\"\(prop)\"]}\n"
        req.withCString { _ = write(fd, $0, strlen($0)) }
        var data = Data()
        var buf = [UInt8](repeating: 0, count: 8192)
        while true {
            let n = read(fd, &buf, buf.count)
            if n <= 0 { break }
            data.append(contentsOf: buf[0..<n])
            if n < buf.count { break }
        }
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return o["data"]
    }

    /// 采集播放实时信息（码率/音轨/字幕/速度/分辨率/HDR），供信息面板显示
    static func fetchInfo() -> MPVInfo {
        var info = MPVInfo()

        if let arr = ipcGet("track-list") as? [[String: Any]] {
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
        if let d = ipcGet("video-bitrate") as? Double { info.videoBitrate = d }
        else if let d = ipcGet("packet-video-bitrate") as? Double { info.videoBitrate = d }
        if let d = ipcGet("audio-bitrate") as? Double { info.audioBitrate = d }
        else if let d = ipcGet("packet-audio-bitrate") as? Double { info.audioBitrate = d }
        if let d = ipcGet("cache-speed") as? Double { info.cacheSpeed = d }

        if let v = ipcGet("video-params") as? [String: Any] {
            info.videoWidth = v["w"] as? Int ?? 0
            info.videoHeight = v["h"] as? Int ?? 0
            let gamma = v["gamma"] as? String ?? ""
            let prim = v["primaries"] as? String ?? ""
            let peak = v["sig-peak"] as? Double ?? 0
            if gamma == "pq" && prim.contains("2020") {
                if Self.doviDetected() {
                    let pf = Self.doviProfile()
                    info.hdr = pf.isEmpty ? "杜比视界 DV (PQ)" : "杜比视界 P\(pf)（DV）"
                } else {
                    info.hdr = peak > 0 ? "HDR10 · \(Int(peak))nit" : "HDR10"
                }
            } else if gamma == "hlg" {
                info.hdr = "HLG"
            } else {
                info.hdr = "SDR"
            }
        }
        return info
    }

    /// 从 mpv 日志检测是否在解杜比视界 RPU（按当前 URL 缓存，避免每秒读文件）
    static func doviDetected() -> Bool {
        scanDovi().dovi
    }

    /// 杜比视界 profile（5 / 7.6 / 8.1 …）：从 libavcodec 打的
    /// 「DOVI configuration record: version: 1.0, profile: 7, level: 6, rpu: 1, el: 1」里捞
    static func doviProfile() -> String { scanDovi().profile }

    private static func scanDovi() -> (dovi: Bool, profile: String) {
        let url = shared.lastURL
        if let c = _doviCache, c.url == url { return (c.dovi, c.profile) }
        let log = (try? String(contentsOfFile: logPath, encoding: .utf8)) ?? ""
        let low = log.lowercased()
        let dovi = low.contains("dovi") || low.contains("dolby vision")
        var profile = ""
        if dovi,
           let r = low.range(of: "profile:") {
            let tail = low[r.upperBound...]
            let num = tail.drop { $0 == " " }.prefix { $0.isNumber || $0 == "." }
            profile = String(num)
        }
        // profile 7 的双层（el=1）在盘上是 7.6，和 Emby 的标注对齐
        if profile == "7", low.contains("el: 1") { profile = "7.6" }
        _doviCache = (url, dovi, profile)
        return (dovi, profile)
    }

    /// 向 mpv 的 IPC socket 发任意命令（如 sub-add 加载弹幕）。
    /// 返回是否真的把命令写进了 socket —— 之前无返回值，起播瞬间 socket 还没建好时
    /// 弹幕命令会被静默丢掉，界面只剩"没有弹幕"。
    @discardableResult
    static func sendCommand(_ cmd: [String]) -> Bool {
        if MPVEmbedEngine.shared.isActive { return MPVEmbedEngine.shared.command(cmd) }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let path = ipcPath
        guard path.utf8.count < 100 else { return false }
        withUnsafeMutableBytes(of: &addr.sun_path) { dst in
            path.withCString { src in
                strncpy(dst.bindMemory(to: CChar.self).baseAddress!, src, 99)
            }
        }
        var tv = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        let rc = withUnsafePointer(to: &addr) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard rc == 0 else { return false }
        let obj: [String: Any] = ["command": cmd]
        guard let d = try? JSONSerialization.data(withJSONObject: obj),
              let s = String(data: d, encoding: .utf8) else { return false }
        let req = s + "\n"
        let written = req.withCString { write(fd, $0, strlen($0)) }
        return written > 0
    }

    /// 同 sendCommand，但把 mpv 的 reply 读回来（最多等 1.5 秒）。
    /// 只看写入字节数不够：写进去了不等于 mpv 接受了（路径不存在、轨道格式不支持都会报 error）。
    static func sendCommandReply(_ cmd: [String]) -> [String: Any]? {
        // 内嵌模式：没有 socket，直接在进程内执行。get_property 要带回 data，其余只看成功与否
        if MPVEmbedEngine.shared.isActive {
            if cmd.first == "get_property", cmd.count >= 2 {
                guard let v = MPVEmbedEngine.shared.getJSON(cmd[1]) else { return nil }
                return ["error": "success", "data": v]
            }
            let ok = MPVEmbedEngine.shared.command(cmd)
            return ["error": ok ? "success" : "failed"]
        }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let path = ipcPath
        guard path.utf8.count < 100 else { return nil }
        withUnsafeMutableBytes(of: &addr.sun_path) { dst in
            path.withCString { src in
                strncpy(dst.bindMemory(to: CChar.self).baseAddress!, src, 99)
            }
        }
        var tv = timeval(tv_sec: 1, tv_usec: 500_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        let rc = withUnsafePointer(to: &addr) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard rc == 0 else { return nil }
        guard let d = try? JSONSerialization.data(withJSONObject: ["command": cmd]),
              let s = String(data: d, encoding: .utf8) else { return nil }
        let req = s + "\n"
        guard req.withCString({ write(fd, $0, strlen($0)) }) > 0 else { return nil }
        var buf = [UInt8](repeating: 0, count: 8192)
        let n = read(fd, &buf, buf.count)
        guard n > 0 else { return nil }
        let chunk = String(decoding: buf[0..<n], as: UTF8.self)
        guard let line = chunk.split(separator: "\n").first,
              let ld = line.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: ld) as? [String: Any] else { return nil }
        return obj
    }

    /// 取 mpv 日志里最有价值的几行错误
    static func tailLog() -> String {
        guard let t = try? String(contentsOfFile: logPath, encoding: .utf8) else { return "" }
        let bad = t.split(separator: "\n").filter {
            $0.contains("[e]") && !$0.contains("AVOption")
        }
        var seen = Set<String>()
        let uniq = bad.filter { seen.insert(String($0.drop(while: { $0 != "]" }))).inserted }
        return uniq.suffix(3).map { line -> String in
            if let r = line.range(of: "][e]") { return String(line[r.upperBound...]) }
            return String(line)
        }.joined(separator: "\n")
    }
}

// MARK: - 播放窗口

@MainActor
final class PlayerWindow: NSObject, NSWindowDelegate {
    static let shared = PlayerWindow()

    private var window: NSWindow?
    private var player: AVPlayer?
    private var playerView: AVPlayerView?
    private var statusObserver: NSKeyValueObservation?
    private var currentURL = ""
    private var currentTitle = ""
    private var currentHeaders: [String: String] = [:]
    private var enginePicker: NSPopUpButton?
    /// 播放失败时回报给主窗口（状态栏 / 弹窗），避免窗口静默消失
    var onFailure: ((String) -> Void)?
    /// 最近一次失败原因（自动换线路时读取）
    private(set) var lastFailure = ""
    /// 用户主动关掉播放窗口
    private(set) var userClosed = false
    /// 当前这次播放实际用的内核
    private var activeEngine: PlayerEngine = .mpv
    private var currentStartAt: Double = 0
    /// 当前弹幕文件路径（mpv 内核生效）
    private var currentDanmaku: String = UserDefaults.standard.string(forKey: SettingsKey.danmaku) ?? ""
    /// 本次播放匹配到的原始弹幕 XML 与 episodeId：面板改设置时用它重排，不必重新请求
    private var danmakuXML: String = ""
    private var danmakuEid: Int = 0
    /// 当前弹幕轨道：文件路径、mpv 里的 sid、重排版次（防止乱序回写）
    private var danmakuPath: String?
    private var danmakuSid: Int?
    private var danmakuRev = 0
    /// 上一次匹配用的片名与集数，「重新匹配」按钮复用它
    private var lastDanmakuQuery: (name: String, episode: String)?

    // MARK: 内嵌 libmpv（画面直接画在本 app 窗口里）
    private var embedView: MPVGLView?
    private var embedHost: NSView?
    /// 播放窗口内的 SwiftUI 浮层（弹幕设置 / 选集 / 信息）；为 nil 表示当前走旧的外部 mpv + 跟随面板
    private(set) var embedOverlay: EmbedOverlayController?

    /// 鼠标晃动/点击画面 → 露出顶部胶囊条和底部控制条，静置几秒自动收起（沉浸观影）
    /// 关掉播放器里的浮层（弹幕/选集/搜索/信息），并同步隐藏浮层容器
    @MainActor func closePanels() {
        guard let ov = embedOverlay else {
            DanmakuPanel.shared.hide(); EpisodePanel.shared.hide(); PlaybackInfoPanel.shared.hide()
            return
        }
        ov.forceHide()
        if let v = embedView { window?.makeFirstResponder(v) }
    }

    @MainActor func wakeOverlay() {
        controlsHost?.isHidden = false
        embedOverlay?.wake()
        scheduleChromeHide()
    }

    @MainActor private func scheduleChromeHide() {
        chromeHideTask?.cancel()
        chromeHideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard let self, !Task.isCancelled else { return }
            // 鼠标还压在底部控制条上就先别收，免得按钮跟人躲猫猫
            if self.mouseOverControls() { self.scheduleChromeHide(); return }
            // 暂停时保留控制条，方便继续播放
            if self.controlsModel.paused { self.scheduleChromeHide(); return }
            self.controlsHost?.isHidden = true
            self.embedOverlay?.hideIfIdle()
        }
    }

    @MainActor private func mouseOverControls() -> Bool {
        guard let w = window else { return false }
        let p = w.convertPoint(fromScreen: NSEvent.mouseLocation)
        let inside = w.contentView?.bounds.contains(p) ?? false
        return inside && p.y < 56
    }
    /// 窗口内底部控制条（进度 / 播放暂停 / 画面比例 / 全屏）
    private var controlsHost: NSHostingView<PlayerControlsBar>?
    private let controlsModel = PlayerControlsModel()
    private var controlsTimer: Timer?
    private var chromeHideTask: Task<Void, Never>?
    private var mouseMonitor: Any?
    private var escMonitor: Any?
    /// 画面上拖动的弹幕区域框
    private var areaEditor: DanmakuAreaEditor?
    private var areaRefreshTask: Task<Void, Never>?
    var isEmbedded: Bool { MPVEmbedEngine.shared.isActive }

    var hasDanmakuData: Bool { !danmakuXML.isEmpty }

    /// 播放中切集：不重启 mpv，用 loadfile 换片，再按 Monica 的顺序重挂弹幕。
    @MainActor
    func switchTo(url: String, title: String, headers: [String: String],
                  vodName: String, episodeName: String) async {
        danmakuRev += 1              // 让上一集还在跑的 render 作废
        let oldSid = danmakuSid
        danmakuSid = nil
        danmakuPath = nil
        danmakuXML = ""
        danmakuEid = 0
        currentURL = url
        currentTitle = title
        currentHeaders = headers
        currentStartAt = 0
        lastFailure = ""
        window?.title = title

        guard activeEngine == .mpv, MPVEngine.shared.pid > 0 else {
            play(url: url, title: title, headers: headers, engine: .mpv)
            return
        }
        if let sid = oldSid { MPVEngine.sendCommand(["sub-remove", String(sid)]) }
        guard MPVEngine.sendCommand(["loadfile", url, "replace"]) else {
            // socket 掉了：退回重启进程，至少能看
            play(url: url, title: title, headers: headers, engine: .mpv)
            return
        }
        await Self.waitForNewFile()
        let st = DanmakuStyle.load()
        MPVEngine.sendCommand(["set_property", "sub-delay", String(st.delay)])
        MPVEngine.sendCommand(["set_property", "sub-visibility", Self.danmakuHidden ? "no" : "yes"])
        loadDanmaku(vodName: vodName, episode: episodeName)
        NotificationCenter.default.post(name: .xtvEpisodeChanged, object: nil)
    }

    /// 等 loadfile 真的换好：time-pos 连续两次能读且不再剧烈回跳
    static func waitForNewFile(timeout: Double = 8) async {
        let deadline = Date().addingTimeInterval(timeout)
        var last: Double = -1
        while Date() < deadline {
            try? await Task.sleep(nanoseconds: 250_000_000)
            if let r = MPVEngine.sendCommandReply(["get_property", "time-pos"]),
               r["error"] as? String == "success",
               let d = r["data"] as? Double {
                if last >= 0, abs(d - last) < 6, d >= 0 { return }
                last = d
            }
        }
    }

    @MainActor
    func rematchDanmaku() {
        guard let q = lastDanmakuQuery else { return }
        danmakuXML = ""; danmakuEid = 0
        loadDanmaku(vodName: q.name, episode: q.episode)
    }

    /// 默认内核（设置面板里改，auto 表示按格式判断）
    var preferredEngine: PlayerEngine {
        get { PlayerEngine(rawValue: UserDefaults.standard.string(forKey: SettingsKey.defaultEngine) ?? "auto") ?? .auto }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: SettingsKey.defaultEngine) }
    }

    private var autoFallback: Bool {
        UserDefaults.standard.object(forKey: SettingsKey.autoFallback) as? Bool ?? true
    }

    /// 播放并等待结果：true = 真的出画面了；false = 失败（原因见 lastFailure）
    /// 供 Store 自动换线路使用。
    func playAndWait(url: String, title: String, headers: [String: String], engine: PlayerEngine? = nil, startAt: Double = 0) async -> Bool {
        lastFailure = ""
        userClosed = false
        play(url: url, title: title, headers: headers, engine: engine, startAt: startAt)
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline {
            try? await Task.sleep(nanoseconds: 500_000_000)
            if userClosed { lastFailure = "已关闭播放"; return false }
            if !lastFailure.isEmpty { return false }
            if activeEngine == .aether {
                if let e = AetherKit.shared.engine {
                    if e.state == .playing || e.state == .paused {
                        let vis = await MainActor.run { window?.isVisible ?? false }
                        if vis { return true }
                    }
                    if case .error(let m) = e.state { lastFailure = m; return false }
                }
            } else if activeEngine == .mpv {
                if MPVEngine.shared.pid > 0 {
                    if Self.mpvStarted() { return true }
                } else if MPVEngine.shared.lastExit == 0 {
                    // mpv 正常退出 = 用户看完/主动关掉，不算失败
                    return true
                }
            } else if let item = player?.currentItem, item.status == .readyToPlay {
                let vis = await MainActor.run { window?.isVisible ?? false }
                if vis { return true }
            }
        }
        if lastFailure.isEmpty { lastFailure = "等了 20 秒没有出画面" }
        return false
    }

    /// mpv 是否已经建立视频/音频输出
    static func mpvStarted() -> Bool {
        guard let t = try? String(contentsOfFile: MPVEngine.logPath, encoding: .utf8) else { return false }
        if t.contains("Exiting...") { return false }
        return t.contains("VO: [") || t.contains("AO: [")
    }

    /// 播放窗口是否还开着（Emby 上报进度判断用）
    var isOpen: Bool {
        guard let w = window, !userClosed else { return false }
        return w.isVisible
    }

    /// 当前播放进度（秒）：内嵌 mpv / 独立 mpv / 系统内核三套都覆盖
    func positionSeconds() -> Double {
        if MPVEmbedEngine.shared.isActive { return MPVEmbedEngine.shared.pos }
        if activeEngine == .system, let t = player?.currentTime().seconds, t.isFinite, t > 0 { return t }
        return MPVEngine.shared.pos
    }

    func play(url: String, title: String, headers: [String: String], engine: PlayerEngine? = nil, startAt: Double = 0) {
        // NSWindow / AVPlayer 必须在主线程创建，否则 AppKit 直接抛异常崩溃
        if !Thread.isMainThread {
            DispatchQueue.main.sync { self.play(url: url, title: title, headers: headers, engine: engine, startAt: startAt) }
            return
        }
        // 换片了：先把上一条 Emby 进度结算掉（Emby 播放器随后会重新 begin）
        EmbyPlayback.shared.end()
        currentStartAt = startAt
        guard let u = URL(string: url.trimmingCharacters(in: .whitespacesAndNewlines)) else { return }
        currentURL = url
        currentTitle = title
        currentHeaders = headers
        lastFailure = ""
        userClosed = false

        let chosen = engine ?? (preferredEngine == .auto ? .auto : preferredEngine)
        // 弹幕只能叠在 mpv 上：auto 时默认走 mpv，否则用户会看到"有弹幕源但没弹幕"
        let preferMPVForDanmaku = UserDefaults.standard.object(forKey: SettingsKey.danmakuPreferMPV) as? Bool ?? true
        if chosen == .auto, preferMPVForDanmaku, MPVEngine.available {
            playWithMPV()
            return
        }
        if chosen == .aether {
            playWithAether(u)
        } else if chosen == .mpv || (chosen == .auto && Self.isMPVOnly(url)) {
            playWithMPV()
        } else {
            playWithSystem(u)
        }
    }

    // MARK: AetherEngine 内核（双层杜比）

    private func playWithAether(_ u: URL) {
        assert(Thread.isMainThread, "playWithAether 必须主线程")
        guard AetherKit.available else {
            lastFailure = "AetherEngine 不可用"
            onFailure?("AetherEngine 不可用，已退回 mpv")
            playWithMPV()
            return
        }
        activeEngine = .aether
        MPVEngine.shared.stop()
        player?.pause()
        if window == nil { buildWindow() }
        window?.contentView = AetherKit.shared.view
        window?.title = currentTitle
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        let headers = currentHeaders
        let start = currentStartAt
        Task { @MainActor in
            do {
                try await AetherKit.shared.load(url: u, headers: headers, startAt: start)
            } catch {
                let msg = "AetherEngine 播放失败：\(error.localizedDescription)"
                self.lastFailure = msg
                self.showErrorOverlay(msg)
                self.onFailure?(msg)
                LogStore.shared.error("播放", "AetherEngine", msg)
            }
        }
    }

    /// 判断 AVFoundation 吃不吃得下
    static func isMPVOnly(_ url: String) -> Bool {
        let s = url.lowercased()
        let exts = [".mkv", ".avi", ".rmvb", ".rmvb", ".flv", ".wmv", ".m2ts", ".iso", ".divx", ".m4v?rmvb"]
        if exts.contains(where: { s.contains($0) }) { return true }
        return false
    }

    // MARK: 系统内核

    private func playWithSystem(_ u: URL) {
        assert(Thread.isMainThread, "playWithSystem 必须主线程")
        activeEngine = .system
        MPVEngine.shared.stop()
        var h = currentHeaders
        if h["User-Agent"] == nil { h["User-Agent"] = Net.ua }
        let opts: [String: Any] = ["AVURLAssetHTTPHeaderFieldsKey": h]
        let asset = AVURLAsset(url: u, options: opts)
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 8

        if let p = player {
            p.replaceCurrentItem(with: item)
            p.play()
        } else {
            let p = AVPlayer(playerItem: item)
            p.appliesMediaSelectionCriteriaAutomatically = true
            player = p
            let pv = AVPlayerView()
            pv.player = p
            pv.controlsStyle = .floating
            pv.allowsPictureInPicturePlayback = true
            playerView = pv
        }
        if window == nil { buildWindow() }
        window?.contentView = playerView
        window?.title = currentTitle
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        statusObserver?.invalidate()
        statusObserver = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                if item.status == .failed {
                    let msg = item.error?.localizedDescription ?? "未知错误"
                    // 自动模式下系统内核失败 → 无提示降级到 mpv
                    if self.preferredEngine == .auto, self.autoFallback, MPVEngine.available {
                        self.playWithMPV()
                    } else {
                        self.showErrorOverlay("播放失败：\(msg)\n\(u.absoluteString.prefix(120))")
                        self.lastFailure = msg
                        self.onFailure?("播放失败：\(msg)")
                    }
                }
            }
        }
    }

    // MARK: mpv 内核

    private func playWithMPV() {
        assert(Thread.isMainThread, "playWithMPV 必须主线程")
        activeEngine = .mpv
        player?.pause()
        if MPVEmbedEngine.supported {
            playEmbedded()
            return
        }
        window?.orderOut(nil)
        MPVEngine.shared.onExit = { [weak self] status, log in
            guard status != 0 else { return }
            var why = "这条线路的地址播不了（mpv \(status)）"
            if log.contains("inflate returned error") || log.contains("png_pipe") {
                why = "这条线路把视频伪装成图片下发，本机解不开，换一条线路"
            } else if log.contains("403") || log.contains("Forbidden") {
                why = "地址被服务器拒绝（403），换一条线路"
            } else if log.contains("404") {
                why = "地址已失效（404），换一条线路"
            } else if log.contains("Not detecting m3u8") {
                why = "这条线路返回的不是有效视频流，换一条线路"
            }
            self?.lastFailure = why
            self?.onFailure?(why + (log.isEmpty ? "" : "\n\n" + log))
        }
        do {
            try MPVEngine.shared.play(url: currentURL, title: currentTitle, headers: currentHeaders, startAt: currentStartAt, subFile: currentDanmaku.isEmpty ? nil : currentDanmaku)
            // 关键：mpv 是独立进程，必须把本 app 重新激活，否则它的窗口会藏在别的窗口后面
            NSApp.activate(ignoringOtherApps: true)
            watchMPVWindow()
            // 信息面板不再自动弹出，需要时点右上角「信息」
            PlaybackInfoPanel.shared.hide()
            // 画面右上角留一个「弹幕」小入口，面板收起来也点得到
            PlaybackOverlayBar.shared.show()
            DanmakuPanel.shared.relayout()
        } catch {
            // mpv 再失败就退回系统，并提示
            if let u = URL(string: currentURL) {
                playWithSystem(u)
                showErrorOverlay("mpv 内核启动失败：\(error.localizedDescription)")
            }
        }
    }

    // MARK: 内嵌播放（画面、弹幕、面板全在同一个窗口里）

    @MainActor
    private func playEmbedded() {
        let w = embedWindow()
        let view = embedPlayerView()
        _ = MPVEmbedEngine.shared.activate(view: view)
        MPVEmbedEngine.shared.onFileLoaded = { [weak self] in
            // 换片后 mpv 会重置字幕选择：把延迟和可见性重新压回去（弹幕轨道由 loadDanmaku 负责）
            let st = DanmakuStyle.load()
            MPVEmbedEngine.shared.setProperty("sub-delay", String(st.delay))
            MPVEmbedEngine.shared.setProperty("sub-visibility",
                                             self?.currentHidden ?? false ? "no" : "yes")
            // 起播前拿不到真实画面比例，这里补一次：比例变了就按真实画面重排弹幕
            if let self, abs(self.currentVideoAspect() - self.danmakuAspectUsed) > 0.02 {
                self.refreshDanmakuStyle()
            }
        }
        MPVEmbedEngine.shared.onPlaybackEnded = { [weak self] _ in
            self?.embedOverlay?.hide()
        }
        MPVEmbedEngine.shared.play(url: currentURL, title: currentTitle,
                                   headers: currentHeaders, startAt: currentStartAt,
                                   subFile: currentDanmaku.isEmpty ? nil : currentDanmaku)
        w.title = currentTitle
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        // 旧的外部进程面板全部收起来，避免两套 UI 重叠
        PlaybackInfoPanel.shared.hide()
        PlaybackOverlayBar.shared.hide()
        DanmakuPanel.shared.hide()
        EpisodePanel.shared.hide()
        embedOverlay?.show()
        w.makeFirstResponder(view)
    }

    private var currentHidden: Bool { Self.danmakuHidden }

    @MainActor
    private func embedWindow() -> NSWindow {
        if let w = window, embedView != nil { return w }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 660),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.center()
        w.minSize = NSSize(width: 480, height: 300)
        w.backgroundColor = .black

        let host = NSView(frame: NSRect(x: 0, y: 0, width: 1100, height: 660))
        host.autoresizesSubviews = true
        let gl = MPVGLView(frame: host.bounds)
        gl.autoresizingMask = [.width, .height]
        host.addSubview(gl)
        w.contentView = host
        // 浮层只覆盖自己那块矩形，不铺满画面（Monica：铺满会吞掉播放器鼠标事件）
        embedOverlay = EmbedOverlayController(container: host)
        embedOverlay?.state.title = currentTitle
        embedOverlay?.state.onDismiss = { [weak self] in
            guard let self, let v = self.embedView else { return }
            self.window?.makeFirstResponder(v)
        }
        embedOverlay?.state.onAdjustArea = { [weak self] in
            self?.embedOverlay?.state.close()
            self?.beginDanmakuAreaAdjust()
        }
        installControls(in: host)
        embedView = gl
        embedHost = host
        window = w
        return w
    }

    @MainActor
    private func embedPlayerView() -> MPVGLView {
        if let v = embedView { return v }
        _ = embedWindow()
        return embedView!
    }

    // MARK: 手动拖动弹幕区域

    /// 画面（视频实际画面）在 GL 视图里的矩形；铺满模式就是整个视图
    private func pictureRectInView() -> NSRect {
        guard let v = embedView else { return .zero }
        let b = v.bounds
        if controlsModel.aspectMode == 1 { return b }        // 铺满：裁切填满
        let aspect = currentVideoAspect()
        var w = b.width, h = b.width / aspect
        if h > b.height { h = b.height; w = b.height * aspect }
        return NSRect(x: b.midX - w / 2, y: b.midY - h / 2, width: w, height: h)
    }

    @MainActor
    func beginDanmakuAreaAdjust() {
        guard let host = embedHost, let v = embedView else { return }
        let st = DanmakuStyle.load()
        if areaEditor == nil {
            let e = DanmakuAreaEditor(frame: host.bounds)
            e.autoresizingMask = [.width, .height]
            e.onChange = { [weak self] top, area in
                self?.applyDanmakuArea(top: top, area: area)
            }
            e.onFinish = { [weak self] in self?.endDanmakuAreaAdjust() }
            host.addSubview(e)
            areaEditor = e
        }
        guard let e = areaEditor else { return }
        e.pictureRect = pictureRectInView()
        e.configure(top: st.top, area: st.area)
        e.isHidden = false
        window?.makeFirstResponder(e)
    }

    @MainActor
    func endDanmakuAreaAdjust() {
        areaEditor?.isHidden = true
        areaRefreshTask?.cancel()
        refreshDanmakuStyle()
        if let v = embedView { window?.makeFirstResponder(v) }
    }

    /// 拖动中实时写回设置并限流重排（80ms 一次，避免每条弹幕都重算 1.5 万行）
    @MainActor
    private func applyDanmakuArea(top: Double, area: Double) {
        var st = DanmakuStyle.load()
        st.top = top
        st.area = area
        st.save()
        areaRefreshTask?.cancel()
        areaRefreshTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 80_000_000)
            guard !Task.isCancelled else { return }
            self.refreshDanmakuStyle()
        }
    }

    // MARK: 窗口内控制条（普通播放器该有的东西）

    @MainActor
    private func installControls(in host: NSView) {
        controlsModel.paused = false
        controlsModel.danmakuOn = !Self.danmakuHidden
        let bar = PlayerControlsBar(
            model: controlsModel,
            onSeek: { [weak self] t in self?.seekTo(t) },
            onPlayPause: { [weak self] in self?.togglePlayPause() },
            onSkip: { [weak self] d in self?.skip(by: d) },
            onAspect: { [weak self] in self?.cycleAspect() },
            onFullscreen: { [weak self] in self?.window?.toggleFullScreen(nil) },
            onDanmaku: { [weak self] in self?.toggleDanmakuFromControls() },
            onEpisodes: { [weak self] in self?.embedOverlay?.state.toggle(.episodes) }
        )
        let hv = NSHostingView(rootView: bar)
        hv.wantsLayer = false
        host.addSubview(hv)
        hv.frame = NSRect(x: 0, y: 0, width: host.bounds.width, height: 40)
        // 只压住底部一条，不铺满画面（铺满会吞掉播放器的鼠标事件）
        hv.autoresizingMask = [.width, .maxYMargin]
        controlsHost = hv
        startControlsTimer()
        // 鼠标在窗口里一有动作就把控制条叫回来
        if mouseMonitor == nil {
            mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved]) { [weak self] e in
                guard let self, e.window === self.window || e.window === self.embedOverlay?.window else { return e }
                self.wakeOverlay()
                return e
            }
        }
        if escMonitor == nil {
            // Esc 先关浮层，没有浮层时才交给 mpv（退出全屏等）
            escMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] e in
                guard let self, e.window === self.window || e.window === self.embedOverlay?.window, e.keyCode == 53 else { return e }
                if let ov = self.embedOverlay, ov.state.panel != .none {
                    self.closePanels()
                    return nil
                }
                return e
            }
        }
        wakeOverlay()
    }

    private func startControlsTimer() {
        controlsTimer?.invalidate()
        controlsTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self, MPVEmbedEngine.shared.isActive else { return }
            let e = MPVEmbedEngine.shared
            self.controlsModel.pos = e.pos
            if e.duration > 0 { self.controlsModel.duration = e.duration }
            self.controlsModel.paused = (e.getString("pause") ?? "no") == "yes"
            self.controlsModel.danmakuOn = !Self.danmakuHidden
        }
    }

    @MainActor private func stopMouseMonitor() {
        if let m = mouseMonitor { NSEvent.removeMonitor(m); mouseMonitor = nil }
        if let m = escMonitor { NSEvent.removeMonitor(m); escMonitor = nil }
        chromeHideTask?.cancel(); chromeHideTask = nil
    }

    private func stopControlsTimer() {
        controlsTimer?.invalidate()
        controlsTimer = nil
    }

    @MainActor
    func seekTo(_ t: Double) {
        let d = max(controlsModel.duration, 0)
        let target = d > 0 ? min(max(t, 0), d) : max(t, 0)
        _ = MPVEmbedEngine.shared.command("seek \(String(format: "%.3f", target)) absolute")
        controlsModel.pos = target
    }

    @MainActor
    func skip(by delta: Double) {
        _ = MPVEmbedEngine.shared.command("seek \(String(format: "%.3f", delta)) relative")
    }

    @MainActor
    func togglePlayPause() {
        _ = MPVEmbedEngine.shared.command("cycle pause")
        controlsModel.paused.toggle()
    }

    /// 画面尺寸：适应 → 铺满 → 16:9 → 4:3，循环
    @MainActor
    func cycleAspect() {
        let next = (controlsModel.aspectMode + 1) % PlayerControlsModel.aspectTitles.count
        controlsModel.aspectMode = next
        let e = MPVEmbedEngine.shared
        switch next {
        case 1:                                   // 铺满：裁切填充
            e.setProperty("video-aspect-override", "-1")
            e.setProperty("panscan", "1.0")
        case 2:                                   // 强制 16:9
            e.setProperty("panscan", "0")
            e.setProperty("video-aspect-override", "1.777778")
        case 3:                                   // 强制 4:3
            e.setProperty("panscan", "0")
            e.setProperty("video-aspect-override", "1.333333")
        default:                                  // 适应：按片源比例
            e.setProperty("panscan", "0")
            e.setProperty("video-aspect-override", "-1")
        }
        if abs(currentVideoAspect() - danmakuAspectUsed) > 0.02 { refreshDanmakuStyle() }
    }

    @MainActor
    private func toggleDanmakuFromControls() {
        toggleDanmakuVisible()
        controlsModel.danmakuOn = !Self.danmakuHidden
    }

    // MARK: 窗口

    private func buildWindow() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 660),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.contentView = playerView
        w.titlebarAppearsTransparent = true
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.center()
        w.minSize = NSSize(width: 480, height: 300)
        window = w
        installAccessory(on: w)
    }

    /// 标题栏右侧：内核切换 + 外部播放器
    private func installAccessory(on w: NSWindow) {
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 8

        let picker = NSPopUpButton(frame: .zero, pullsDown: false)
        picker.addItems(withTitles: PlayerEngine.allCases.map { $0.short })
        picker.selectItem(at: PlayerEngine.allCases.firstIndex(of: preferredEngine) ?? 0)
        picker.target = self
        picker.action = #selector(engineChanged(_:))
        picker.controlSize = .small
        enginePicker = picker
        stack.addArrangedSubview(picker)

        let ext = NSPopUpButton(frame: .zero, pullsDown: false)
        ext.addItem(withTitle: "用其他播放器")
        let list = ExternalPlayer.installedList
        if list.isEmpty {
            ext.menu?.addItem(NSMenuItem(title: "未检测到 VLC / IINA / Infuse", action: nil, keyEquivalent: ""))
        } else {
            ext.menu?.addItem(.separator())
            for p in list {
                let it = NSMenuItem(title: p.name, action: #selector(openExternal(_:)), keyEquivalent: "")
                it.target = self
                it.representedObject = p.id
                ext.menu?.addItem(it)
            }
        }
        ext.controlSize = .small
        stack.addArrangedSubview(ext)

        let copy = NSButton(title: "复制链接", target: self, action: #selector(copyLink))
        copy.controlSize = .small
        copy.bezelStyle = .rounded
        stack.addArrangedSubview(copy)

        let dm = NSButton(title: "弹幕", target: self, action: #selector(pickDanmaku))
        dm.controlSize = .small
        dm.bezelStyle = .rounded
        dm.toolTip = "加载本地 .ass / .srt 弹幕字幕（mpv 内核）"
        stack.addArrangedSubview(dm)

        let dmSet = NSButton(title: "弹幕设置", target: self, action: #selector(openDanmakuPanel))
        dmSet.controlSize = .small
        dmSet.bezelStyle = .rounded
        dmSet.toolTip = "延迟 / 字号 / 描边 / 速度 / 透明度 / 显示区域 / 筛选"
        stack.addArrangedSubview(dmSet)

        let info = NSButton(title: "信息", target: self, action: #selector(toggleInfo))
        info.controlSize = .small
        info.bezelStyle = .rounded
        info.toolTip = "码率 / 音轨 / 字幕 / 下载速度 / 杜比视界"
        stack.addArrangedSubview(info)

        let vc = NSViewController()
        vc.view = stack
        let acc = NSTitlebarAccessoryViewController()
        acc.view = stack
        acc.layoutAttribute = .right
        w.addTitlebarAccessoryViewController(acc)
    }

    @objc private func engineChanged(_ sender: NSPopUpButton) {
        let e = PlayerEngine.allCases[sender.indexOfSelectedItem]
        preferredEngine = e
        play(url: currentURL, title: currentTitle, headers: currentHeaders, engine: e == .auto ? .auto : e)
    }

    @objc private func toggleInfo() {
        PlaybackInfoPanel.shared.toggle()
    }

    @objc private func openDanmakuPanel() {
        DanmakuPanel.shared.toggle()
    }

    @objc private func openExternal(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String,
              let p = ExternalPlayer.known.first(where: { $0.id == id }) else { return }
        p.open(url: currentURL, headers: currentHeaders)
    }

    @objc private func copyLink() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(currentURL, forType: .string)
    }

    /// 选择弹幕文件：mpv 内核直接热加载，其他内核切到 mpv 重播
    @objc func pickDanmaku() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.init(filenameExtension: "ass")!, .init(filenameExtension: "srt")!]
        panel.allowsMultipleSelection = false
        panel.message = "选择弹幕字幕文件（.ass / .srt）"
        panel.begin { [weak self] resp in
            guard resp == .OK, let url = panel.url else { return }
            guard let self else { return }
            self.currentDanmaku = url.path
            UserDefaults.standard.set(url.path, forKey: SettingsKey.danmaku)
            if self.activeEngine == .mpv, MPVEngine.shared.pid > 0 {
                if MPVEngine.sendCommand(["sub-add", url.path, "select"]) {
                    self.onFailure?("已加载弹幕：\(url.lastPathComponent)")
                    LogStore.shared.info("弹幕", self.currentTitle, "手动加载 \(url.lastPathComponent)")
                } else {
                    self.onFailure?("弹幕文件已选好，但 mpv 没接收（IPC 连不上），重启播放试试")
                    LogStore.shared.error("弹幕", self.currentTitle, "sub-add 发送失败：\(url.path)")
                }
            } else {
                // 不是 mpv 内核：切到 mpv 带上弹幕重新播
                self.preferredEngine = .mpv
                self.play(url: self.currentURL, title: self.currentTitle, headers: self.currentHeaders, engine: .mpv)
                self.onFailure?("已切到 mpv 内核并加载弹幕：\(url.lastPathComponent)")
            }
        }
    }

    /// 当前视频画面的宽高比。ASS 的 PlayRes 必须跟画面一致，
    /// 否则 libass 会把 16:9 的坐标系铺到 4:3 画面上，弹幕整体跑偏/被裁。
    private var danmakuAspectUsed: Double = 16.0 / 9.0

    private func currentVideoAspect() -> Double {
        if let a = MPVEngine.ipcQuery("video-params/aspect"), a > 0.3, a < 4.0 { return a }
        return 16.0 / 9.0
    }

    /// 按片名+集数从弹幕 API 拉取弹幕并热加载（不阻塞播放）
    func loadDanmaku(vodName: String, episode: String) {
        lastDanmakuQuery = (vodName, episode)
        let api = (UserDefaults.standard.string(forKey: SettingsKey.danmakuAPI) ?? "")
            .trimmingCharacters(in: .whitespaces)
        // 不内置任何源：没配就明确跳过，别偷偷用公共实例
        guard !api.isEmpty else {
            LogStore.shared.info("弹幕", vodName, "未配置弹幕接口，跳过（设置 → 弹幕 API 里添加）")
            return
        }
        Task { @MainActor in
            do {
                let (xml, eid) = try await DanmakuClient.fetchXML(base: api, fileName: vodName, episode: episode)
                self.danmakuXML = xml
                self.danmakuEid = eid
                let ass = try self.writeDanmakuAss()
                guard FileManager.default.fileExists(atPath: ass) else {
                    LogStore.shared.warn("弹幕", vodName, "弹幕文件没写成功：\(ass)")
                    return
                }
                self.currentDanmaku = ass
                guard self.activeEngine == .mpv, MPVEngine.shared.pid > 0 else {
                    LogStore.shared.info("弹幕", vodName, "弹幕已取到（\(episode)），当前不是 mpv 内核，切到 mpv 才显示")
                    return
                }
                // 起播瞬间 IPC socket 可能还没建好：连不上就重试；连上了但 mpv 报错就一次说清
                for attempt in 0..<15 {
                    if let r = MPVEngine.sendCommandReply(["sub-add", ass, "select"]) {
                        if (r["error"] as? String) == "success" {
                            self.danmakuPath = ass
                            self.danmakuSid = Self.subTrackId(externalPath: ass)
                            // 用户可能已经设过延迟，新轨道要重新应用
                            _ = MPVEngine.sendCommand(["set_property", "sub-delay", String(DanmakuStyle.load().delay)])
                            LogStore.shared.info("弹幕", vodName, "已加载 \(episode)\(attempt > 0 ? "（重试 \(attempt) 次）" : "")")
                        } else {
                            let why = (r["error"] as? String) ?? "未知错误"
                            LogStore.shared.error("弹幕", vodName, "mpv 拒绝加载弹幕（\(why)）：\(ass)")
                        }
                        return
                    }
                    try? await Task.sleep(nanoseconds: 300_000_000)
                }
                LogStore.shared.error("弹幕", vodName, "弹幕文件已生成但 mpv 没接收（IPC 连不上）：\(ass)")
            } catch {
                let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                LogStore.shared.warn("弹幕", vodName, msg)
            }
        }
    }

    /// 当前播放标题：弹幕搜索面板拿它当默认关键词
    var playingTitle: String { currentTitle }

    /// 手动指定弹幕（搜索面板选中某一集后调用）：替换当前弹幕轨
    @MainActor
    func applyManualDanmaku(episodeId: Int, episodeTitle: String) {
        let api = (UserDefaults.standard.string(forKey: SettingsKey.danmakuAPI) ?? "")
            .trimmingCharacters(in: .whitespaces)
        guard !api.isEmpty else {
            LogStore.shared.warn("弹幕", episodeTitle, "未配置弹幕接口，先在设置 → 弹幕 API 里添加")
            return
        }
        guard MPVEngine.shared.pid > 0 else {
            LogStore.shared.warn("弹幕", episodeTitle, "没有 mpv 内核，先起播再加载弹幕")
            return
        }
        Task { @MainActor in
            do {
                guard let xml = try await DanmakuClient.commentXML(base: api, episodeId: episodeId),
                      !xml.isEmpty else { throw DanmakuError.empty }
                self.danmakuXML = xml
                self.danmakuEid = episodeId
                let ass = try self.writeDanmakuAss()
                self.currentDanmaku = ass
                let oldSid = self.danmakuSid
                let r = MPVEngine.sendCommandReply(["sub-add", ass, "select"])
                guard (r?["error"] as? String) == "success" else {
                    LogStore.shared.error("弹幕", episodeTitle, "mpv 拒绝加载：\((r?["error"] as? String) ?? "未知")")
                    return
                }
                self.danmakuPath = ass
                self.danmakuSid = Self.subTrackId(externalPath: ass)
                if let s = oldSid, s != self.danmakuSid {
                    _ = MPVEngine.sendCommand(["sub-remove", String(s)])
                }
                _ = MPVEngine.sendCommand(["set_property", "sub-delay", String(DanmakuStyle.load().delay)])
                LogStore.shared.info("弹幕", episodeTitle, "手动加载成功（eid \(episodeId)）")
            } catch {
                let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                LogStore.shared.warn("弹幕", episodeTitle, msg)
            }
        }
    }

    /// 用当前「弹幕设置」把 XML 重排成 ass：改字号/速度/透明度/延迟后调这里，再用 sub-reload 生效
    @MainActor
    @discardableResult
    func writeDanmakuAss() throws -> String {
        guard !danmakuXML.isEmpty else { throw DanmakuError.empty }
        let aspect = currentVideoAspect()
        danmakuAspectUsed = aspect
        let ass = DanmakuAss.convert(xml: danmakuXML, aspect: aspect)
        guard !ass.isEmpty else { throw DanmakuError.empty }
        let path = (NSTemporaryDirectory() as NSString).appendingPathComponent("xtv-danmaku-\(danmakuEid > 0 ? danmakuEid : 0).ass")
        try ass.write(toFile: path, atomically: true, encoding: .utf8)
        return path
    }

    /// 面板改完立刻生效，不用重新匹配、不用重开播放
    @MainActor
    func refreshDanmakuStyle() {
        guard !danmakuXML.isEmpty else { return }
        danmakuRev += 1
        let rev = danmakuRev
        let xml = danmakuXML
        let style = DanmakuStyle.load()
        let aspect = currentVideoAspect()
        danmakuAspectUsed = aspect
        let oldPath = danmakuPath
        let oldSid = danmakuSid
        let eid = danmakuEid
        // 后台重排：1.5 万条在主线程解析会掉帧
        Task.detached(priority: .utility) {
            let ass = DanmakuAss.render(items: DanmakuAss.parse(xml: xml), style: style, aspect: aspect)
            let path = (NSTemporaryDirectory() as NSString)
                .appendingPathComponent("xtv-danmaku-\(eid)-r\(rev).ass")
            try? ass.write(toFile: path, atomically: true, encoding: .utf8)
            await MainActor.run { [weak self] in
                guard let self, self.danmakuRev == rev else { return }
                guard self.activeEngine == .mpv, MPVEngine.shared.pid > 0 else { return }
                // 新文件新轨道，再删旧轨：不依赖 mpv 是否缓存过同名文件，也不会堆轨道
                let added = MPVEngine.sendCommandReply(["sub-add", path, "select"])
                self.danmakuPath = path
                self.currentDanmaku = path
                self.danmakuSid = Self.subTrackId(externalPath: path)
                if let s = oldSid, s != self.danmakuSid {
                    _ = MPVEngine.sendCommandReply(["sub-remove", "\(s)"])
                }
                if let p = oldPath, p != path { try? FileManager.default.removeItem(atPath: p) }
                _ = MPVEngine.sendCommand(["set_property", "sub-delay", String(style.delay)])
                _ = MPVEngine.sendCommand(["set_property", "sub-visibility",
                                           Self.danmakuHidden ? "no" : "yes"])
                if (added?["error"] as? String) != "success" {
                    LogStore.shared.warn("弹幕", "设置", "新弹幕轨道没挂上，沿用旧轨道")
                } else {
                    LogStore.shared.info("弹幕", "设置", "已按新设置重排（第 \(rev) 版）")
                }
            }
        }
    }

    /// 只改延迟：mpv 属性，零重排
    @MainActor
    func applyDanmakuDelay() {
        guard MPVEngine.shared.pid > 0 else { return }
        _ = MPVEngine.sendCommand(["set_property", "sub-delay", String(DanmakuStyle.load().delay)])
    }

    static var danmakuHidden: Bool {
        UserDefaults.standard.object(forKey: "xtv.dmHidden") as? Bool ?? false
    }

    /// 从 mpv 的 track-list 里找这条字幕文件的 sid
    static func subTrackId(externalPath: String) -> Int? {
        var reply: [String: Any]?
        for _ in 0..<3 {
            reply = MPVEngine.sendCommandReply(["get_property", "track-list"])
            if let data = reply?["data"] as? [[String: Any]], !data.isEmpty {
                for t in data {
                    let ext = (t["external-filename"] as? String) ?? (t["external-filename"] as? NSString).map(String.init) ?? ""
                    if ext == externalPath, let id = t["id"] as? Int { return id }
                    if ext == externalPath, let id = t["id"] as? Int64 { return Int(id) }
                }
            }
            Thread.sleep(forTimeInterval: 0.15)
        }
        return nil
    }

    /// 临时开关弹幕（不删文件，随时切回来）
    @MainActor
    func toggleDanmakuVisible() {
        guard MPVEngine.shared.pid > 0 else { return }
        let on = !(UserDefaults.standard.object(forKey: "xtv.dmHidden") as? Bool ?? false)
        UserDefaults.standard.set(on, forKey: "xtv.dmHidden")
        _ = MPVEngine.sendCommand(["set", "sub-visibility", on ? "no" : "yes"])
    }

    /// mpv 窗口是独立进程的窗口，起播后要确保它被带到最前面；
    /// 若 12 秒内都没出现窗口（或进程已退出），把 mpv 日志末尾报给用户，而不是静默。
    private func watchMPVWindow() {
        let deadline = Date().addingTimeInterval(12)
        func tick() {
            let pid = MPVEngine.shared.pid
            let visible = pid > 0 && Self.mpvHasWindow(pid: pid)
            if visible {
                Self.bringMPVToFront(pid: pid)
                return
            }
            if Date() > deadline {
                let tail = MPVEngine.tailLog()
                let why = MPVEngine.tailLog().contains("inflate") ? "这条线路把视频伪装成图片下发，本机解不开" : "没有出画面，地址可能已失效"
                lastFailure = why
                onFailure?(why + (tail.isEmpty ? "" : "\n\n" + tail))
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { tick() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { tick() }
    }

    static func mpvHasWindow(pid: Int32) -> Bool {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.contains { ($0[kCGWindowOwnerPID as String] as? Int32) == pid }
    }

    static func bringMPVToFront(pid: Int32) {
        guard let app = NSRunningApplication(processIdentifier: pid) else { return }
        app.activate(options: [.activateAllWindows])
    }

    static func mpvLogTail() -> String {
        guard let t = try? String(contentsOfFile: MPVEngine.logPath, encoding: .utf8) else { return "（无 mpv 日志）" }
        let lines = t.split(separator: "\n").filter { !$0.hasPrefix("[") || $0.contains("error") || $0.contains("Failed") }
        return lines.suffix(4).joined(separator: "\n")
    }

    private func showErrorOverlay(_ text: String) {
        guard let pv = window?.contentView else { return }
        let label = NSTextField(wrappingLabelWithString: text)
        label.textColor = .white
        label.backgroundColor = .clear
        label.alignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        pv.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: pv.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: pv.centerYAnchor),
            label.widthAnchor.constraint(lessThanOrEqualTo: pv.widthAnchor, multiplier: 0.8)
        ])
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { label.removeFromSuperview() }
    }

    func stop() {
        player?.pause()
        AetherKit.shared.stop()
        window?.orderOut(nil)
        if MPVEmbedEngine.shared.isActive { MPVEmbedEngine.shared.stopPlayback() }
        MPVEngine.shared.stop()
        PlaybackInfoPanel.shared.hide()
        DanmakuPanel.shared.hide()
        EpisodePanel.shared.hide()
        PlaybackOverlayBar.shared.hide()
    }

    func windowWillClose(_ notification: Notification) {
        userClosed = true
        player?.pause()
        AetherKit.shared.pause()
        // 内嵌内核：关窗即完整销毁（GL render ctx → 事件线程 → mpv_terminate_destroy），
        // 不靠 deinit，也不跨窗口复用（Monica 复核：deinit 里做 GL 清理时机不可靠）
        if MPVEmbedEngine.shared.isActive {
            stopControlsTimer()
            stopMouseMonitor()
            MPVEmbedEngine.shared.shutdown()
            embedView = nil
            embedOverlay = nil
            controlsHost = nil
            embedHost = nil
            window = nil
        }
    }
}
