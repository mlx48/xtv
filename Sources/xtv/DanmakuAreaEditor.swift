import AppKit

/// 画面上的「弹幕显示区域」调整框：拖动内部上下移动，拖下边缘改高度，Esc/回车收工。
/// 直接叠在 GL 画面之上，松手立刻写回 DanmakuStyle 并重排弹幕。
final class DanmakuAreaEditor: NSView {
    /// 画面（视频实际画面）在视图坐标里的矩形
    var pictureRect: NSRect = .zero {
        didSet { needsDisplay = true }
    }
    /// 从画面顶部算的起点比例、占画面高度的比例
    private(set) var topRatio: Double = 0
    private(set) var areaRatio: Double = 1

    var onChange: ((Double, Double) -> Void)?
    var onFinish: (() -> Void)?

    private enum Drag { case none, move, resize }
    private var drag: Drag = .none
    private var dragStart = NSPoint.zero
    private var startTop: Double = 0
    private var startArea: Double = 1

    override var acceptsFirstResponder: Bool { true }
    override var isFlipped: Bool { false }

    func configure(top: Double, area: Double) {
        topRatio = min(max(top, 0), 0.8)
        areaRatio = min(max(area, 0.15), 1.0 - topRatio)
        needsDisplay = true
    }

    /// 区域框在视图坐标里的矩形（AppKit 原点在左下）
    private var boxRect: NSRect {
        let p = pictureRect
        guard p.height > 1 else { return .zero }
        let h = p.height * CGFloat(areaRatio)
        let y = p.maxY - p.height * CGFloat(topRatio) - h
        return NSRect(x: p.minX, y: y, width: p.width, height: h)
    }

    private var handleRect: NSRect {
        let b = boxRect
        return NSRect(x: b.midX - 34, y: b.minY - 7, width: 68, height: 14)
    }

    /// 下边缘命中带：整条下边框附近都算改高度，符合常见播放器的习惯
    private func isOnBottomEdge(_ p: NSPoint) -> Bool {
        let b = boxRect
        guard b.height > 1 else { return false }
        return abs(p.y - b.minY) <= 16 && p.x >= b.minX - 4 && p.x <= b.maxX + 4
    }

    override func draw(_ dirtyRect: NSRect) {
        guard pictureRect.height > 1 else { return }
        let b = boxRect
        NSColor.systemBlue.withAlphaComponent(0.10).setFill()
        b.fill()
        let path = NSBezierPath(rect: b.insetBy(dx: 1, dy: 1))
        path.lineWidth = 2
        NSColor.systemBlue.withAlphaComponent(0.85).setStroke()
        path.stroke()

        // 下边缘的拖动手柄
        let h = handleRect
        NSColor.systemBlue.withAlphaComponent(0.9).setFill()
        NSBezierPath(roundedRect: h, xRadius: 4, yRadius: 4).fill()

        let tip = "拖动中间上下移动 · 拖下边缘改高度 · Esc 完成"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let size = (tip as NSString).size(withAttributes: attrs)
        let pad: CGFloat = 6
        let badge = NSRect(x: b.minX + 8, y: b.minY + size.height + pad * 2 + 6,
                           width: size.width + pad * 2, height: size.height + pad)
        NSColor.black.withAlphaComponent(0.55).setFill()
        NSBezierPath(roundedRect: badge, xRadius: 5, yRadius: 5).fill()
        (tip as NSString).draw(at: NSPoint(x: badge.minX + pad, y: badge.minY + pad / 2), withAttributes: attrs)
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        dragStart = convert(event.locationInWindow, from: nil)
        startTop = topRatio
        startArea = areaRatio
        drag = isOnBottomEdge(dragStart) ? .resize : .move
        if drag == .resize { NSCursor.resizeUpDown.set() }
    }

    override func mouseDragged(with event: NSEvent) {
        guard drag != .none, pictureRect.height > 1 else { return }
        let p = convert(event.locationInWindow, from: nil)
        let dh = Double((p.y - dragStart.y) / pictureRect.height)
        if drag == .resize {
            // 拖下边缘：顶边不动，底边跟着鼠标走（视图 y 向上为正，高度与 y 反向）
            let newArea = min(max(startArea - dh, 0.15), 1.0 - topRatio)
            areaRatio = newArea
        } else {
            // 移动：整体上下平移，底部不能超出画面
            let maxTop = max(0, 1.0 - areaRatio - 0.02)
            topRatio = min(max(startTop - dh, 0), min(0.8, maxTop))
        }
        needsDisplay = true
        onChange?(topRatio, areaRatio)
    }

    override func mouseUp(with event: NSEvent) {
        drag = .none
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 || event.keyCode == 36 {   // Esc / Enter
            onFinish?()
            return
        }
        super.keyDown(with: event)
    }
}