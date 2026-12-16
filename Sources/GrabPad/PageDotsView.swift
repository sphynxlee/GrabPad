import AppKit

final class PageDotsView: NSView {
    var count = 0 {
        didSet {
            isHidden = count <= 1
            needsDisplay = true
        }
    }

    var index = 0 {
        didSet { needsDisplay = true }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard count > 1 else { return }
        let spacing: CGFloat = 16
        let total = CGFloat(count - 1) * spacing
        var x = bounds.midX - total / 2
        let y = bounds.midY
        for dot in 0..<count {
            let color: NSColor = dot == index ? .white : NSColor.white.withAlphaComponent(0.35)
            color.setFill()
            NSBezierPath(ovalIn: CGRect(x: x - 3, y: y - 3, width: 6, height: 6)).fill()
            x += spacing
        }
    }
}
