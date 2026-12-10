import SwiftUI
import AppKit

// MARK: - 播放信息面板（码率/音轨/字幕/下载速度/杜比视界），参考 SenPlayer 的 OSD

struct PlaybackInfoView: View {
    @State private var info = MPVInfo()
    @State private var timer: Timer?
    /// 内嵌播放页里显示时，标题栏带一个关闭按钮
    var onClose: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("播放信息").font(.headline)
                Spacer()
                if let onClose {
                    Button { onClose() } label: { Image(systemName: "xmark") }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                }
            }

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
        .padding(14)
        .frame(width: 300)
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.96))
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

// MARK: - 信息面板窗口（悬浮在播放窗口旁）

final class PlaybackInfoPanel {
    static let shared = PlaybackInfoPanel()
    private var panel: NSPanel?

    func toggle() {
        if let p = panel, p.isVisible {
            p.orderOut(nil)
        } else {
            show()
        }
    }

    func show() {
        let panelSize = NSSize(width: 320, height: 560)
        if panel == nil {
            let hosting = NSHostingController(rootView: PlaybackInfoView())
            hosting.view.frame = NSRect(origin: .zero, size: panelSize)
            let p = NSPanel(contentRect: NSRect(origin: .zero, size: panelSize),
                            styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel],
                            backing: .buffered, defer: false)
            p.contentViewController = hosting
            p.title = "播放信息"
            p.isFloatingPanel = true
            p.level = .statusBar
            p.hidesOnDeactivate = false
            p.isReleasedWhenClosed = false
            panel = p
        }
        // 停靠屏幕右侧，避免挡住 mpv 画面中央；用固定尺寸，不能依赖 panel.frame（首次为 0）
        if let screen = NSScreen.main ?? panel?.screen {
            let vf = screen.visibleFrame
            let x = vf.maxX - panelSize.width - 20
            let y = vf.midY - panelSize.height / 2
            panel?.setFrame(NSRect(origin: NSPoint(x: x, y: y), size: panelSize), display: true)
        }
        panel?.orderFrontRegardless()
    }

    func hide() { panel?.orderOut(nil) }
}