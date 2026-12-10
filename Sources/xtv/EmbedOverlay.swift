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
    @Published var danmakuHidden = UserDefaults.standard.object(forKey: "xtv.dmHidden") as? Bool ?? false

    var onResize: ((NSSize) -> Void)?
    /// 面板收起后把键盘焦点还给播放画面（否则空格/方向键不生效）
    var onDismiss: (() -> Void)?
    /// 弹幕设置面板里点「拖动调整」时回调给播放窗口
    var onAdjustArea: (() -> Void)?

    func toggle(_ p: EmbedPanel) {
        panel = (panel == p) ? .none : p
        onResize?(panel.size)
        if panel == .none { onDismiss?() }
    }

    func close() {
        panel = .none
        onResize?(panel.size)
        onDismiss?()
    }
}

struct EmbedOverlayView: View {
    @ObservedObject var state: EmbedOverlayState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            pillBar

            if state.panel != .none {
                panelBody
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(0.12), lineWidth: 1))
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(0)
    }

    private var pillBar: some View {
        HStack(spacing: 6) {
            pill("弹幕", icon: "text.bubble", active: state.panel == .danmaku) { state.toggle(.danmaku) }
            pill("搜索", icon: "magnifyingglass", active: state.panel == .search) { state.toggle(.search) }
            pill("选集", icon: "list.number", active: state.panel == .episodes) { state.toggle(.episodes) }
            pill("信息", icon: "info.circle", active: state.panel == .info) { state.toggle(.info) }
        }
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
                DanmakuSettingsView(onClose: { state.close() },
                                    onAdjustArea: { state.onAdjustArea?() })
            }
            .frame(height: 560)
        case .search:
            DanmakuSearchView { state.close() }
                .frame(height: 450)
        case .episodes:
            EpisodeListView { state.close() }
                .frame(height: 420)
        case .info:
            PlaybackInfoView { state.close() }
                .frame(height: 390)
        case .none:
            EmptyView()
        }
    }
}

/// 把 SwiftUI 浮层塞进播放窗口，并让它只占自己的矩形
final class EmbedOverlayController {
    let hosting: NSHostingView<EmbedOverlayView>
    let state = EmbedOverlayState()
    private weak var container: NSView?

    init(container: NSView) {
        self.container = container
        hosting = NSHostingView(rootView: EmbedOverlayView(state: state))
        hosting.wantsLayer = false
        container.addSubview(hosting)
        state.onResize = { [weak self] size in self?.layout(size) }
        layout(state.panel.size)
        hosting.isHidden = true
    }

    func show() { hosting.isHidden = false; layout(state.panel.size) }
    func hide() { hosting.isHidden = true }
    var isVisible: Bool { !hosting.isHidden }

    /// 左上角对齐：窗口变大变小时都贴在左上
    func layout(_ size: NSSize) {
        guard let c = container else { return }
        let pad: CGFloat = 12
        let h = min(size.height, max(60, c.bounds.height - pad * 2))
        let w = min(size.width, max(120, c.bounds.width - pad * 2))
        hosting.frame = NSRect(x: pad, y: c.bounds.height - h - pad, width: w, height: h)
        hosting.autoresizingMask = [.minYMargin]
    }
}