import SwiftUI
import UIKit

/// 弹幕层：Canvas + TimelineView 逐帧画，滚动/顶部/底部三种模式。
/// 区域以「视频画面」为基准，上下黑边里也能正常出弹幕。
struct DanmakuOverlay: View {
    let items: [DmItem]
    let position: () -> Double
    var fontSize: CGFloat = 20
    var opacity: Double = 0.9
    var speed: Double = 9
    var areaTop: Double = 0.02
    var areaBottom: Double = 0.96
    var enabled = true

    var body: some View {
        TimelineView(.animation) { _ in
            Canvas { ctx, size in
                guard enabled, !items.isEmpty else { return }
                let t = position()
                let top = size.height * areaTop
                let laneH = fontSize * 1.35
                let lanes = max(1, Int((size.height * (areaBottom - areaTop)) / laneH))

                for (i, it) in items.enumerated() {
                    let elapsed = t - it.time
                    if elapsed < -0.2 { continue }

                    let font = UIFont.boldSystemFont(ofSize: fontSize)
                    let attrs: [NSAttributedString.Key: Any] = [
                        .font: font,
                        .foregroundColor: UIColor(red: CGFloat((it.color >> 16) & 0xFF) / 255,
                                                  green: CGFloat((it.color >> 8) & 0xFF) / 255,
                                                  blue: CGFloat(it.color & 0xFF) / 255,
                                                  alpha: 1),
                    ]
                    let str = NSAttributedString(string: it.text, attributes: attrs)
                    let w = str.size().width
                    let lane = i % lanes
                    let y = top + CGFloat(lane) * laneH

                    var x: CGFloat = 0
                    if it.mode == 1 || it.mode == 2 || it.mode == 3 {
                        let dur = max(3.0, speed + Double(w) / 120.0)
                        if elapsed > dur { continue }
                        x = size.width - CGFloat(elapsed / dur) * (size.width + w)
                    } else {
                        if elapsed > 5 { continue }
                        x = max(0, (size.width - w) / 2)
                    }

                    var layer = ctx
                    layer.opacity = opacity
                    layer.addFilter(.shadow(color: .black.opacity(0.9), radius: 1.6, x: 0, y: 0))
                    layer.draw(Text(str), at: CGPoint(x: x, y: y), anchor: .topLeading)
                }
            }
        }
        .allowsHitTesting(false)
    }
}