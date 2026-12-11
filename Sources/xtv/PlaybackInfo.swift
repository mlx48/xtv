import SwiftUI
import AppKit

// MARK: - 播放信息面板（码率/音轨/字幕/下载速度/杜比视界），参考 SenPlayer 的 OSD

struct PlaybackInfoView: View {
    @State private var info = MPVInfo()
    @State private var timer: Timer?
    /// 内嵌播放页里显示时，标题栏带一个关闭按钮
    var onClose: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Image(systemName: "info.circle").font(.caption)
                Text("播放信息").font(.system(size: 13, weight: .semibold))
                Spacer()
                if let onClose {
                    Button { onClose() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                    .buttonStyle(.plain)
                    .help("关闭（点画面或按 Esc 也会收起）")
                }
            }
            .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 8)

            ScrollView(showsIndicators: false) {
        VStack(alignment: .leading, spacing: 9) {

            Group {
                row("视频码率", info.videoBitrate > 0 ? "\(Int(info.videoBitrate / 1000)) kbps" : "—")
                row("音频码率", info.audioBitrate > 0 ? "\(Int(info.audioBitrate / 1000)) kbps" : "—")
                row("分辨率", info.videoWidth > 0 ? "\(info.videoWidth)×\(info.videoHeight)" : "—")
                row("视频编码", info.videoCodec.isEmpty ? "—" : info.videoCodec)
                row("动态范围", info.hdr)
                row("下载速度", info.cacheSpeed > 0 ? Self.byteText(info.cacheSpeed) + "/s" : "—")
            }

            Divider()

            Text("音轨").font(.subheadline.bold())
            if info.audioTracks.isEmpty {
                Text("无可用音轨").font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(info.audioTracks) { t in
                    Button {
                        MPVEngine.sendCommand(["set", "aid", "\(t.id)"])
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: t.selected ? "checkmark.circle.fill" : "circle")
                            Text(Self.trackName(t)).lineLimit(1)
                            Spacer()
                        }.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .font(.callout)
                }
            }

            Divider()

            Text("字幕").font(.subheadline.bold())
            Button {
                MPVEngine.sendCommand(["set", "sid", "no"])
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: info.subTracks.allSatisfy { !$0.selected } ? "checkmark.circle.fill" : "circle")
                    Text("关闭字幕")
                    Spacer()
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain).font(.callout)
            ForEach(info.subTracks) { t in
                Button {
                    MPVEngine.sendCommand(["set", "sid", "\(t.id)"])
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: t.selected ? "checkmark.circle.fill" : "circle")
                        Text(Self.trackName(t)).lineLimit(1)
                        Spacer()
                    }.contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .font(.callout)
            }

            Divider()

            Text("弹幕").font(.subheadline.bold())
            Button {
                DanmakuPanel.shared.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "slider.horizontal.3")
                    Text("弹幕设置（延迟/字号/速度/筛选）")
                    Spacer()
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain).font(.callout)
            Button {
                PlayerWindow.shared.pickDanmaku()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "captions.bubble")
                    Text("加载本地 .ass / .srt")
                    Spacer()
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain).font(.callout)
            .help("自定义弹幕 API 已在「设置 → 配置源」配置，播放时自动匹配")
        }
        .padding(.horizontal, 14).padding(.bottom, 14)
            }
        }
        .frame(width: 300)
        .foregroundStyle(.white)
        .background(Color.black.opacity(0.72))
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
        .onAppear { startRefresh() }
        .onDisappear { timer?.invalidate(); timer = nil }
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack {
            Text(k).foregroundStyle(.secondary)
            Spacer()
            Text(v).monospacedDigit()
        }
        .font(.callout)
    }

    private func startRefresh() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { _ in
            DispatchQueue.global(qos: .utility).async {
                let i = MPVEngine.fetchInfo()
                DispatchQueue.main.async { self.info = i }
            }
        }
    }

    static func trackName(_ t: MPVTrack) -> String {
        var parts: [String] = []
        if !t.title.isEmpty { parts.append(t.title) }
        else if !t.lang.isEmpty { parts.append(t.lang) }
        if !t.codec.isEmpty { parts.append(t.codec.uppercased()) }
        return parts.isEmpty ? "轨道 \(t.id)" : parts.joined(separator: " · ")
    }

    static func byteText(_ b: Double) -> String {
        if b >= 1_048_576 { return String(format: "%.1f MB", b / 1_048_576) }
        if b >= 1024 { return String(format: "%.0f KB", b / 1024) }
        return "\(Int(b)) B"
    }
}

// MARK: - 信息面板窗口（贴播放窗口右侧，可关闭、会自己收起）

final class InfoPanelWindow: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class PlaybackInfoPanel {
    static let shared = PlaybackInfoPanel()
    private var panel: InfoPanelWindow?
    private var hideTimer: Timer?
    private let size = NSSize(width: 300, height: 560)

    var isVisible: Bool { panel?.isVisible ?? false }

    func toggle() {
        if isVisible { hide() } else { show() }
    }

    func show() {
        if panel == nil {
            let host = NSHostingController(rootView: PlaybackInfoView { [weak self] in self?.hide() })
            host.view.frame = NSRect(origin: .zero, size: size)
            let p = InfoPanelWindow(contentRect: NSRect(origin: .zero, size: size),
                                    styleMask: [.borderless, .nonactivatingPanel],
                                    backing: .buffered, defer: false)
            p.contentViewController = host
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.level = .floating
            p.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
            p.hidesOnDeactivate = false
            p.isReleasedWhenClosed = false
            p.isMovableByWindowBackground = true
            panel = p
        }
        place()
        panel?.orderFrontRegardless()
        // 20 秒没操作自己收起，避免一直挡画面
        hideTimer?.invalidate()
        hideTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: false) { [weak self] _ in
            guard let self else { return }
            if NSEvent.mouseLocation != .zero,
               let f = self.panel?.frame, f.contains(NSEvent.mouseLocation) { return }
            self.hide()
        }
    }

    func hide() {
        hideTimer?.invalidate(); hideTimer = nil
        panel?.orderOut(nil)
    }

    /// 贴播放窗口右侧；没有播放窗口就贴主屏右侧，并保证整块都在屏幕内
    private func place() {
        guard let p = panel else { return }
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        guard let vf = (screen ?? NSScreen.screens.first)?.visibleFrame else { return }
        var x = vf.maxX - size.width - 16
        var y = vf.midY - size.height / 2
        if let r = PlayerOverlayPanel.mpvWindowRect() {
            x = r.maxX - size.width - 12
            y = r.maxY - size.height - 12
        }
        x = min(max(x, vf.minX + 8), vf.maxX - size.width - 8)
        y = min(max(y, vf.minY + 8), vf.maxY - size.height - 8)
        p.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
    }

    func hideIfNotInUse() { hide() }
}
