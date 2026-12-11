import SwiftUI
import AppKit

// MARK: - 播放界面里的弹幕设置（参考 SenPlayer：延迟、字号、描边、行距、速度、透明度、区域、字体、筛选）

struct DanmakuSettingsView: View {
    @State private var style = DanmakuStyle.load()
    @State private var hidden = UserDefaults.standard.object(forKey: "xtv.dmHidden") as? Bool ?? false
    @State private var pending: Task<Void, Never>?
    var onClose: (() -> Void)? = nil
    /// 点「拖动调整」：由播放窗口在画面上弹一个可拖动的区域框
    var onAdjustArea: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("弹幕设置").font(.system(size: 15, weight: .semibold))
                if PlayerWindow.shared.hasDanmakuData {
                    Text("已加载").font(.caption2)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.2), in: Capsule())
                } else {
                    Text("未匹配").font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                if let onClose {
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .semibold))
                            .frame(width: 26, height: 26)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .help("关闭（Esc）")
                }
            }

            stepperRow("延迟显示", value: $style.delay, range: -60...60, step: 1, unit: "s",
                       note: "弹幕比画面慢就调小，片头比弹幕长就调大")

            VStack(alignment: .leading, spacing: 4) {
                HStack { Text("字体大小"); Spacer(); Text("\(Int(style.fontSize))").monospacedDigit() }
                    .font(.system(size: 12))
                Slider(value: $style.fontSize, in: 14...72, step: 1)
            }
            HStack { Text("描边大小"); Spacer(); Text(String(format: "%.1f", style.outline)).monospacedDigit() }
                .font(.system(size: 12))
            Slider(value: $style.outline, in: 0...5, step: 0.5)

            HStack { Text("间距大小"); Spacer(); Text("\(Int(style.spacing * 100))%").monospacedDigit() }
                .font(.system(size: 12))
            Slider(value: $style.spacing, in: 1.0...2.0, step: 0.05)

            HStack { Text("弹幕速度"); Spacer(); Text("\(Int(style.speed * 100))%").monospacedDigit() }
                .font(.system(size: 12))
            Slider(value: $style.speed, in: 0.5...2.0, step: 0.05)

            HStack { Text("不透明度"); Spacer(); Text("\(Int(style.opacity * 100))%").monospacedDigit() }
                .font(.system(size: 12))
            Slider(value: $style.opacity, in: 0.2...1.0, step: 0.05)

            HStack { Text("显示区域"); Spacer(); Text("\(Int(style.area * 100))%").monospacedDigit() }
                .font(.system(size: 12))
            Slider(value: $style.area, in: 0.15...1.0, step: 0.05)

            HStack { Text("起始位置"); Spacer(); Text("\(Int(style.top * 100))%").monospacedDigit() }
                .font(.system(size: 12))
            Slider(value: $style.top, in: 0...0.8, step: 0.02)

            Button {
                onAdjustArea()
            } label: {
                Label("在画面上拖动调整", systemImage: "rectangle.dashed")
                    .font(.system(size: 12))
            }
            .controlSize(.small)

            HStack {
                Text("弹幕字体").font(.system(size: 12))
                Spacer()
                TextField("PingFang SC", text: $style.font)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 130)
            }

            Divider()

            Text("弹幕筛选").font(.system(size: 12, weight: .semibold))
            HStack(spacing: 14) {
                Toggle("浮动", isOn: $style.showScroll)
                Toggle("顶部", isOn: $style.showTop)
                Toggle("底部", isOn: $style.showBottom)
            }
            .toggleStyle(.checkbox)
            .font(.system(size: 12))

            HStack(spacing: 8) {
                Button(hidden ? "显示" : "隐藏") {
                    PlayerWindow.shared.toggleDanmakuVisible()
                    hidden.toggle()
                }
                Button("重匹配") { PlayerWindow.shared.rematchDanmaku() }
                Spacer()
                Button("恢复默认") {
                    style = DanmakuStyle()
                    style.save()
                    PlayerWindow.shared.applyDanmakuDelay()
                    PlayerWindow.shared.refreshDanmakuStyle()
                }
            }
            .controlSize(.small)
            .font(.system(size: 12))
        }
        .padding(14)
        .onChange(of: style) { old, new in
            new.save()
            if old.delay != new.delay { PlayerWindow.shared.applyDanmakuDelay() }
            guard Self.appearanceChanged(old, new) else { return }
            pending?.cancel()
            pending = Task {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard !Task.isCancelled else { return }
                await MainActor.run { PlayerWindow.shared.refreshDanmakuStyle() }
            }
        }
        .onDisappear { pending?.cancel() }
    }

    /// 只改延迟时不该触发重排
    static func appearanceChanged(_ a: DanmakuStyle, _ b: DanmakuStyle) -> Bool {
        a.fontSize != b.fontSize || a.outline != b.outline || a.spacing != b.spacing
            || a.speed != b.speed || a.opacity != b.opacity || a.area != b.area || a.top != b.top
            || a.font != b.font || a.showScroll != b.showScroll
            || a.showTop != b.showTop || a.showBottom != b.showBottom
    }

    private func stepperRow(_ title: String, value: Binding<Double>, range: ClosedRange<Double>,
                            step: Double, unit: String, note: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title).font(.system(size: 12))
                Spacer()
                Text("\(Int(value.wrappedValue))\(unit)").monospacedDigit().font(.system(size: 12))
                Stepper("", value: value, in: range, step: step)
                    .labelsHidden()
                    .controlSize(.small)
            }
            Text(note).font(.system(size: 10)).foregroundStyle(.secondary)
        }
    }
}

// MARK: - 选集（播放页右侧列表，点哪集切哪集）

struct EpisodeListView: View {
    var onClose: (() -> Void)? = nil
    /// 点「拖动调整」：由播放窗口在画面上弹一个可拖动的区域框
    var onAdjustArea: () -> Void = {}
    @State private var tick = 0          // 会话变化时刷新
    @State private var page = 0

    private var session: PlaybackSession { .shared }
    private let pageSize = 40

    var body: some View {
        let eps = session.episodes
        let pages = max(1, Int(ceil(Double(eps.count) / Double(pageSize))))
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.vodName.isEmpty ? "选集" : session.vodName)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                    if !eps.isEmpty {
                        Text("共 \(eps.count) 集 · \(session.flag)")
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if let onClose {
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .semibold))
                            .frame(width: 26, height: 26)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .help("关闭（Esc）")
                }
            }

            if eps.isEmpty {
                Text("当前不是剧集播放，没有可切换的集数")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                if pages > 1 {
                    Picker("", selection: $page) {
                        ForEach(0..<pages, id: \.self) { i in
                            Text("\(i * pageSize + 1)-\(min(eps.count, (i + 1) * pageSize))")
                                .tag(i)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(pageStart..<pageEnd, id: \.self) { i in
                                row(index: i, ep: eps[i])
                                    .id(i)
                            }
                        }
                    }
                    .onAppear { proxy.scrollTo(session.currentIndex, anchor: .center) }
                    .onChange(of: tick) { _, _ in
                        proxy.scrollTo(session.currentIndex, anchor: .center)
                    }
                }
            }
        }
        .padding(12)
        .onAppear { page = session.currentIndex / pageSize }
        .onReceive(NotificationCenter.default.publisher(for: .xtvEpisodeChanged)) { _ in
            tick += 1
            page = session.currentIndex / pageSize
        }
    }

    private var pageStart: Int { min(page * pageSize, max(0, session.episodes.count)) }
    private var pageEnd: Int { min(session.episodes.count, pageStart + pageSize) }

    private func row(index: Int, ep: Episode) -> some View {
        let current = index == session.currentIndex
        return Button {
            session.switchTo(index)
        } label: {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(current ? Color.accentColor.opacity(0.9) : Color.primary.opacity(0.08))
                    if current {
                        Image(systemName: "speaker.wave.2.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                    } else {
                        Text("\(index + 1)")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: 28, height: 28)

                VStack(alignment: .leading, spacing: 1) {
                    Text(cleanName(ep.name))
                        .font(.system(size: 13, weight: current ? .semibold : .regular))
                        .lineLimit(2)
                    if index == session.currentIndex {
                        Text("正在播放").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                if current {
                    Rectangle().fill(Color.accentColor).frame(width: 3)
                        .clipShape(Capsule())
                }
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(current ? Color.accentColor.opacity(0.15) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// 「第12集」这类前缀和序号重复，去掉再显示
    private func cleanName(_ name: String) -> String {
        let n = name.trimmingCharacters(in: .whitespaces)
        if n.range(of: "^第?\\d+[集话期]$", options: .regularExpression) != nil {
            return "第 \(n.filter(\.isNumber)) 集"
        }
        return n
    }
}

extension Notification.Name {
    static let xtvEpisodeChanged = Notification.Name("xtv.episodeChanged")
}

// MARK: - 播放器内的浮层（无标题栏，贴在画面右侧，跟随窗口移动/缩放）

/// 弹幕设置与选集共用一套「贴住 mpv 窗口」的浮层逻辑
class PlayerOverlayPanel {
    let panel: NSPanel
    private var followTask: Task<Void, Never>?
    private var lastRect: NSRect = .zero
    private var userHidden = false

    init(size: NSSize, view: AnyView) {
        panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.level = .floating
        panel.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: view)
        host.wantsLayer = true
        panel.contentView = host
    }

    var isVisible: Bool { panel.isVisible }

    func show() {
        userHidden = false
        layout()
        panel.orderFrontRegardless()
        startFollowing()
    }

    func hide() {
        userHidden = true
        followTask?.cancel()
        followTask = nil
        panel.orderOut(nil)
    }

    func toggle() { isVisible ? hide() : show() }

    func relayout() { if panel.isVisible { layout() } }

    private func startFollowing() {
        followTask?.cancel()
        followTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let moved = await MainActor.run { self.layout() }
                try? await Task.sleep(nanoseconds: moved ? 120_000_000 : 400_000_000)
            }
        }
    }

    /// 贴到 mpv 窗口内的右侧；取不到窗口（最小化/退出/在别的 Space）就收起
    @discardableResult
    func layout() -> Bool {
        guard !userHidden else { return false }
        guard let r = Self.mpvWindowRect(), r.width > 240 else {
            if panel.isVisible { panel.orderOut(nil) }
            return false
        }
        if !panel.isVisible { panel.orderFrontRegardless() }

        let center = NSPoint(x: r.midX, y: r.midY)
        let screen = NSScreen.screens.first { $0.frame.contains(center) } ?? NSScreen.main
        let vf = screen?.visibleFrame ?? r

        let width: CGFloat = 320
        let inset: CGFloat = 14
        let height = min(600, max(200, min(r.height, vf.height) - 60))

        var x = r.maxX - width - inset
        var y = r.midY - height / 2
        if r.width < width * 1.6 { y = r.minY + inset }
        x = min(max(x, vf.minX + inset), vf.maxX - width - inset)
        y = min(max(y, vf.minY + inset), vf.maxY - height - inset)

        let frame = NSRect(x: x, y: y, width: width, height: height)
        panel.setFrame(frame, display: true)
        defer { lastRect = frame }
        return abs(lastRect.minX - frame.minX) > 1 || abs(lastRect.minY - frame.minY) > 1
            || abs(lastRect.height - frame.height) > 1
    }

    /// mpv 是独立进程，用 CGWindowList 取它的窗口矩形（最大那块）
    static func mpvWindowRect() -> NSRect? {
        let pid = MPVEngine.shared.pid
        guard pid > 0 else { return nil }
        let opts: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(opts, kCGNullWindowID) as? [[String: Any]] else { return nil }
        var best: CGRect?
        for w in list {
            guard let wpid = w[kCGWindowOwnerPID as String] as? pid_t, wpid == pid else { continue }
            guard let b = w[kCGWindowBounds as String] as? [String: CGFloat] else { continue }
            let r = CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0)
            guard r.width > 240, r.height > 160 else { continue }
            if best == nil || r.width * r.height > best!.width * best!.height { best = r }
        }
        guard let cg = best else { return nil }
        // CGWindow 坐标原点在主屏（有菜单栏那块）左上；用主屏高度翻转，别用 NSScreen.main
        let primaryTop = NSScreen.screens.first?.frame.maxY ?? NSScreen.main?.frame.maxY ?? 0
        return NSRect(x: cg.minX, y: primaryTop - cg.maxY, width: cg.width, height: cg.height)
    }
}

final class DanmakuPanel {
    static let shared = DanmakuPanel()
    private lazy var box = PlayerOverlayPanel(
        size: NSSize(width: 320, height: 600),
        view: AnyView(DanmakuOverlayRoot(onClose: { MainActor.assumeIsolated { DanmakuPanel.shared.hide() } })))

    @MainActor func show() {
        // 内嵌播放页里改走窗口内的 SwiftUI 面板，不再开跟随浮窗
        if let ov = PlayerWindow.shared.embedOverlay {
            ov.state.panel = .danmaku
            ov.layout(EmbedPanel.danmaku.size)
            return
        }
        PlaybackInfoPanel.shared.hide()
        box.show()
    }
    @MainActor func hide() {
        if let ov = PlayerWindow.shared.embedOverlay { ov.state.close(); return }
        box.hide()
    }
    @MainActor func toggle() {
        if let ov = PlayerWindow.shared.embedOverlay {
            ov.state.toggle(.danmaku)
            return
        }
        box.isVisible ? box.hide() : show()
    }
    func relayout() { box.relayout() }
}

final class EpisodePanel {
    static let shared = EpisodePanel()
    private lazy var box = PlayerOverlayPanel(
        size: NSSize(width: 320, height: 600),
        view: AnyView(EpisodeOverlayRoot(onClose: { MainActor.assumeIsolated { EpisodePanel.shared.hide() } })))

    @MainActor func show() {
        NotificationCenter.default.post(name: .xtvEpisodeChanged, object: nil)
        if let ov = PlayerWindow.shared.embedOverlay {
            ov.state.panel = .episodes
            ov.layout(EmbedPanel.episodes.size)
            return
        }
        PlaybackInfoPanel.shared.hide()
        box.show()
    }
    @MainActor func hide() {
        if let ov = PlayerWindow.shared.embedOverlay { ov.state.close(); return }
        box.hide()
    }
    @MainActor func toggle() {
        if let ov = PlayerWindow.shared.embedOverlay {
            ov.state.toggle(.episodes)
            return
        }
        box.isVisible ? box.hide() : show()
    }
    func relayout() { box.relayout() }
}

/// 深色磨砂底：播放器上的浮层统一用它，避免浅色模式下惨白一片
struct DarkPanelBackground: View {
    var radius: CGFloat = 14
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: radius, style: .continuous).fill(.ultraThinMaterial)
            RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Color.black.opacity(0.62))
        }
    }
}

/// 浮层外观：圆角、毛玻璃、和播放器融为一体
struct DanmakuOverlayRoot: View {
    var onClose: () -> Void
    var body: some View {
        DanmakuSettingsView(onClose: onClose)
            .environment(\.colorScheme, .dark)
            .background(DarkPanelBackground())
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .shadow(color: .black.opacity(0.35), radius: 14, y: 4)
    }
}

struct EpisodeOverlayRoot: View {
    var onClose: () -> Void
    var body: some View {
        EpisodeListView(onClose: onClose)
            .environment(\.colorScheme, .dark)
            .background(DarkPanelBackground())
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .shadow(color: .black.opacity(0.35), radius: 14, y: 4)
    }
}

// MARK: - 播放时贴在画面右上角的小入口（弹幕 / 选集）

final class PlaybackOverlayBar {
    static let shared = PlaybackOverlayBar()
    private var panel: NSPanel?
    private var timer: Timer?

    func show() {
        if panel == nil {
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 248, height: 32),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
            p.isOpaque = false
            p.backgroundColor = .clear
            p.level = .floating
            p.hasShadow = false
            p.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
            p.hidesOnDeactivate = false
            p.isReleasedWhenClosed = false
            let host = NSHostingView(rootView: PlaybackPillBar())
            host.frame = NSRect(x: 0, y: 0, width: 248, height: 32)
            p.contentView = host
            panel = p
        }
        place()
        panel?.orderFrontRegardless()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { _ in self.place() }
    }

    func hide() {
        timer?.invalidate(); timer = nil
        panel?.orderOut(nil)
    }

    private func place() {
        guard let r = PlayerOverlayPanel.mpvWindowRect() else { panel?.orderOut(nil); return }
        guard let p = panel else { return }
        // 起播瞬间 mpv 窗口还没上屏，第一次 may 被 orderOut，之后要能自己回来
        if !p.isVisible { p.orderFrontRegardless() }
        p.setFrame(NSRect(x: r.minX + 14, y: r.maxY - 46, width: 248, height: 32), display: true)
    }
}

struct PlaybackPillBar: View {
    @State private var hoverDanmaku = false
    @State private var hoverEpisodes = false
    @State private var hoverInfo = false

    var body: some View {
        HStack(spacing: 6) {
            pill("弹幕", icon: "text.bubble", hover: $hoverDanmaku) {
                EpisodePanel.shared.hide()
                DanmakuPanel.shared.toggle()
            }
            pill("选集", icon: "list.number", hover: $hoverEpisodes) {
                DanmakuPanel.shared.hide()
                EpisodePanel.shared.toggle()
            }
            pill("信息", icon: "info.circle", hover: $hoverInfo) {
                DanmakuPanel.shared.hide()
                EpisodePanel.shared.hide()
                PlaybackInfoPanel.shared.show()
            }
        }
    }

    private func pill(_ title: String, icon: String, hover: Binding<Bool>,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                Text(title)
            }
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 10).padding(.vertical, 6)
            .environment(\.colorScheme, .dark)
            .background {
                ZStack {
                    Capsule().fill(.ultraThinMaterial)
                    Capsule().fill(Color.black.opacity(0.55))
                }
            }
            .overlay(Capsule().strokeBorder(Color.white.opacity(hover.wrappedValue ? 0.35 : 0.15), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .onHover { hover.wrappedValue = $0 }
    }
}