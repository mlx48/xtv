import AppKit
import SwiftUI

// MARK: - 内嵌播放页：GL 画面 + 真·内嵌的弹幕/选集/信息面板
//
// 结构（Monica 定的边界）：
//   容器 NSView ── MPVGLView（libmpv 出画，不是 layer-backed）
//              └── NSHostingView（只覆盖面板自己的矩形，不铺满，避免吞掉播放器鼠标事件）

enum EmbedPanel: String, CaseIterable {
    case none, danmaku, search, episodes, info

    var size: NSSize {
        switch self {
        case .none: return NSSize(width: 300, height: 34)
        case .danmaku: return NSSize(width: 348, height: 620)
        case .search: return NSSize(width: 348, height: 500)
        case .episodes: return NSSize(width: 348, height: 470)
        case .info: return NSSize(width: 320, height: 430)
        }
    }
}

/// SwiftUI 面板内容的实际高度随窗口变化，这里做成可观察状态
final class EmbedOverlayState: ObservableObject {
    @Published var panel: EmbedPanel = .none
    /// 顶部胶囊条是否露出：鼠标动一下出现，静置几秒自动收（移动端是点一下出现）
    @Published var barVisible = false
    /// 顶部条露出时一起显示片名（鼠标晃动即可看到当前在看什么）
    @Published var title = ""
    @Published var danmakuHidden = UserDefaults.standard.object(forKey: "xtv.dmHidden") as? Bool ?? false

    var onResize: ((NSSize) -> Void)?
    /// 面板开关/胶囊显隐变化时通知控制器去做 AppKit 侧的收放
    var onChromeChange: (() -> Void)?
    /// 面板收起后把键盘焦点还给播放画面（否则空格/方向键不生效）
    var onDismiss: (() -> Void)?
    /// 弹幕设置面板里点「拖动调整」时回调给播放窗口
    var onAdjustArea: (() -> Void)?

    func toggle(_ p: EmbedPanel) {
        panel = (panel == p) ? .none : p
        onResize?(panel.size)
        if panel == .none { hold(); wake(); onDismiss?() }
        else { hold(); onChromeChange?(); wake() }
    }

    func close() {
        panel = .none
        onResize?(panel.size)
        wake()
        onDismiss?()
    }

    private var hideWork: Task<Void, Never>?

    /// 鼠标晃到播放器上：胶囊条露出来，静置 3 秒自动收
    func wake() {
        if !barVisible { barVisible = true }
        onChromeChange?()
        hideWork?.cancel()
        guard panel == .none else { return }
        hideWork = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled, let self else { return }
            guard self.panel == .none else { return }
            self.barVisible = false
            self.onChromeChange?()
        }
    }

    /// 面板打开时取消收起计时
    func hold() { hideWork?.cancel() }
}

struct EmbedOverlayView: View {
    @ObservedObject var state: EmbedOverlayState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if state.barVisible {
                VStack(alignment: .leading, spacing: 6) {
                    if !state.title.isEmpty { titleLabel }
                    pillBar
                }
            }

            if state.panel != .none {
                panelBody
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .environment(\.colorScheme, .dark)
                    .background(DarkPanelBackground(radius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(0.14), lineWidth: 1))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onHover { over in
            if over { state.wake() }
            state.onChromeChange?()
        }
    }

    /// 片名后面常被拼上文件名（· [16.1GB]xxx.mkv【S …】），这里只留人能读的部分
    private var displayTitle: String {
        var t = state.title
        if let r = t.range(of: "【") { t = String(t[..<r.lowerBound]) }
        if let r = t.range(of: " · [") { t = String(t[..<r.lowerBound]) }
        for ext in [".mp4", ".mkv", ".ts", ".m3u8", ".flv"] where t.lowercased().hasSuffix(ext) {
            t = String(t.dropLast(ext.count))
        }
        return t.trimmingCharacters(in: .whitespaces)
    }

    private var titleLabel: some View {
        Text(displayTitle)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .truncationMode(.middle)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .frame(maxWidth: 360, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .background(Color.black.opacity(0.5), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
            .allowsHitTesting(false)
    }

    private var pillBar: some View {
        HStack(spacing: 6) {
            pill("弹幕", icon: "text.bubble", active: state.panel == .danmaku) { state.toggle(.danmaku) }
            pill("搜索", icon: "magnifyingglass", active: state.panel == .search) { state.toggle(.search) }
            pill("选集", icon: "list.number", active: state.panel == .episodes) { state.toggle(.episodes) }
            pill("信息", icon: "info.circle", active: state.panel == .info) { state.toggle(.info) }
            if state.panel != .none {
                // 面板内的 × 在 OpenGL 容器里可能被吃掉点击，这里给一个一定点得动的收起入口
                pill("收起", icon: "xmark", active: false) { PlayerWindow.shared.closePanels() }
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func pill(_ title: String, icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 11, weight: .medium))
                Text(title).font(.system(size: 12, weight: .medium))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(active ? Color.accentColor.opacity(0.85) : Color.black.opacity(0.45),
                        in: Capsule())
            .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
        .help(title)
    }

    @ViewBuilder private var panelBody: some View {
        switch state.panel {
        case .danmaku:
            ScrollView {
                DanmakuSettingsView(onClose: nil,
                                    onAdjustArea: { state.onAdjustArea?() })
            }
            .frame(height: 560)
        case .search:
            DanmakuSearchView()
                .frame(height: 450)
        case .episodes:
            EpisodeListView()
                .frame(height: 420)
        case .info:
            PlaybackInfoView()
                .frame(height: 390)
        case .none:
            EmptyView()
        }
    }
}

/// 把 SwiftUI 浮层放进一个独立的无边框子窗口：
/// 内嵌进 OpenGL 播放视图时，SwiftUI 的命中区域会和绘制错位（看得见点不着），
/// 换成真正的 NSPanel 后点击可靠，且能跟着播放窗口一起移动。
private final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class ClearView: NSView {
}

final class EmbedOverlayController {
    /// 活着的面板：新建时先把旧的收掉，避免全屏里出现两套胶囊条
    private static var live: [EmbedOverlayController] = []
    let state = EmbedOverlayState()
    private let panel: OverlayPanel
    private let hosting: NSHostingView<EmbedOverlayView>
    private let holder = ClearView()
    /// SwiftUI 里那颗 × 在非激活浮层窗口上偶发收不到点击，这里再叠一个 AppKit 按钮兜底
    private let closeButton = NSButton()
    private weak var owner: NSWindow?

    var window: NSWindow { panel }

    init(container: NSView) {
        owner = container.window
        hosting = NSHostingView(rootView: EmbedOverlayView(state: state))
        panel = OverlayPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 520),
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.contentView?.wantsLayer = true
        panel.hasShadow = false
        panel.level = .floating
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        holder.wantsLayer = true
        holder.layer?.backgroundColor = NSColor.clear.cgColor
        holder.layer?.isOpaque = false
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        hosting.layer?.isOpaque = false
        holder.addSubview(hosting)
        closeButton.isBordered = false
        closeButton.bezelStyle = .regularSquare
        closeButton.imagePosition = .imageOnly
        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "关闭")
        closeButton.contentTintColor = .secondaryLabelColor
        closeButton.target = self
        closeButton.action = #selector(closeTapped)
        closeButton.toolTip = "关闭（Esc）"
        holder.addSubview(closeButton)
        closeButton.isHidden = true
        panel.contentView = holder
        panel.backgroundColor = .clear
        panel.isOpaque = false
        state.onResize = { [weak self] size in self?.layout(size) }
        state.onChromeChange = { [weak self] in self?.chromeChanged() }
        for other in Self.live where other !== self { other.forceHide() }
        Self.live.append(self)
        layout(state.panel.size)
        if let w = owner {
            w.addChildWindow(panel, ordered: .above)
            for name in [NSWindow.didResizeNotification, NSWindow.didMoveNotification, NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification] {
                NotificationCenter.default.addObserver(forName: name, object: w, queue: .main) { [weak self] _ in
                    guard let self else { return }
                    MainActor.assumeIsolated { self.relayoutAfterChrome() }
                }
            }
        }
        panel.orderOut(nil)
    }

    func show() {
        layout(state.panel.size)
        panel.orderFront(nil)
        state.wake()
    }

    func hide() {
        panel.orderOut(nil)
        state.barVisible = false
    }

    /// 强制收起：面板状态一起清掉，避免只隐藏窗口、状态还停在某个 panel 上
    func forceHide() {
        state.panel = .none
        state.barVisible = false
        panel.orderOut(nil)
    }

    var isVisible: Bool { panel.isVisible }

    /// 鼠标晃进画面 → 露出胶囊条
    func wake() {
        if !panel.isVisible {
            layout(state.panel.size)
            panel.orderFront(nil)
        }
        state.wake()
    }

    /// 控制条整体收起时联动（面板开着就不收）
    func hideIfIdle() {
        guard state.panel == .none else { return }
        state.barVisible = false
        panel.orderOut(nil)
    }

    private func chromeChanged() {
        if state.panel != .none {
            state.hold()
            state.barVisible = true
            layout(state.panel.size)   // 胶囊条显隐会改变需要的总高度
            panel.orderFront(nil)
        } else if state.barVisible {
            layout(state.panel.size)   // 只剩胶囊条，窗口收到 44 高
            panel.orderFront(nil)
        } else {
            panel.orderOut(nil)
        }
    }

    @objc private func closeTapped() { forceHide() }

    /// 进出全屏时窗口坐标系会整体换一套，旧帧会留成一块黑底残影；
    /// 这里先撤掉面板再按新坐标系放回去。
    private func relayoutAfterChrome() {
        let wasVisible = panel.isVisible
        panel.orderOut(nil)
        layout(state.panel.size)
        if wasVisible || state.panel != .none || state.barVisible {
            panel.orderFront(nil)
            hosting.needsDisplay = true
        }
    }

    /// 左上角对齐播放窗口：窗口移动/缩放都贴左上
    func layout(_ size: NSSize) {
        guard let w = owner else { return }
        let pad: CGFloat = 12
        // 胶囊条状态下没有面板内容，宽度按胶囊条实际宽度给，避免被算成 0
        // 胶囊条 + 上方片名两行：片名为空时按一行算
        let barH: CGFloat = state.barVisible ? (state.title.isEmpty ? 44 : 78) : 4
        let base = state.panel == .none ? NSSize(width: 380, height: 0) : size
        let f = w.frame
        let h = min(base.height + barH, max(60, f.height - pad * 2))
        let wd = min(base.width, max(120, f.width - pad * 2))
        // 顶部再让出播放窗口标题栏的高度，胶囊条不压在红绿灯上；全屏没有标题栏，就贴 12pt
        let barAllowance: CGFloat = w.styleMask.contains(.fullScreen) ? 0 : 34
        panel.setFrame(NSRect(x: f.minX + pad, y: f.maxY - pad - barAllowance - h, width: wd, height: h), display: true)
        hosting.frame = NSRect(x: 0, y: 0, width: wd, height: h)
        holder.layer?.backgroundColor = NSColor.clear.cgColor
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView?.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView?.layer?.isOpaque = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        // 面板头部右上角放 ×（SwiftUI 内容顶部偏移 44 的胶囊条 + 8 间距 + 12 内边距）
        if state.panel == .none {
            closeButton.isHidden = true
        } else {
            closeButton.isHidden = false
            closeButton.frame = NSRect(x: wd - 57, y: h - 88, width: 26, height: 26)
        }
        hosting.autoresizingMask = [.width, .height]
        panel.contentView?.layoutSubtreeIfNeeded()
    }
}
