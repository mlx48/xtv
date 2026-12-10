import AppKit
import SwiftUI

/// 播放条状态：进度、时长、暂停、画面比例模式。由 PlayerWindow 定时刷新。
final class PlayerControlsModel: ObservableObject {
    @Published var pos: Double = 0
    @Published var duration: Double = 0
    @Published var paused = false
    @Published var danmakuOn = true
    @Published var aspectMode: Int = 0     // 0 适应 1 铺满 2 16:9 3 4:3

    static let aspectTitles = ["适应", "铺满", "16:9", "4:3"]
    var aspectTitle: String { Self.aspectTitles[min(max(aspectMode, 0), 3)] }
}

/// 窗口内底部控制条：进度、播放/暂停、快退快进、弹幕、画面比例、全屏
struct PlayerControlsBar: View {
    @ObservedObject var model: PlayerControlsModel
    var onSeek: (Double) -> Void
    var onPlayPause: () -> Void
    var onSkip: (Double) -> Void
    var onAspect: () -> Void
    var onFullscreen: () -> Void
    var onDanmaku: () -> Void
    var onEpisodes: () -> Void

    @State private var scrub: Double?

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 10) {
                Text(timeText(scrub ?? model.pos))
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.85))

                Slider(value: Binding(get: { scrub ?? model.pos },
                                      set: { scrub = $0 }),
                       in: 0...max(model.duration, 1)) { editing in
                    if !editing, let s = scrub {
                        onSeek(s)
                        scrub = nil
                    }
                }
                .controlSize(.mini)
                .tint(.white)

                Text(timeText(model.duration))
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.85))

                button(model.paused ? "play.fill" : "pause.fill", tip: model.paused ? "播放" : "暂停", action: onPlayPause)
                button("gobackward.10", tip: "快退 10 秒") { onSkip(-10) }
                button("goforward.10", tip: "快进 10 秒") { onSkip(10) }
                button(model.danmakuOn ? "text.bubble.fill" : "text.bubble", tip: "弹幕开关", action: onDanmaku)
                button("list.number", tip: "选集", action: onEpisodes)

                // 画面尺寸：适应 / 铺满 / 16:9 / 4:3
                Button(action: onAspect) {
                    Text(model.aspectTitle)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.white.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("画面比例")

                button("arrow.up.left.and.arrow.down.right", tip: "全屏", action: onFullscreen)
            }
            .padding(.horizontal, 12)
        }
        .frame(height: 40)
        .background(Color.black.opacity(0.55))
    }

    private func button(_ icon: String, tip: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(tip)
    }

    private func timeText(_ s: Double) -> String {
        guard s.isFinite, s > 0 else { return "00:00" }
        let t = Int(s)
        let h = t / 3600, m = (t % 3600) / 60, sec = t % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%02d:%02d", m, sec)
    }
}