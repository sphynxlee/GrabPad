import AppKit

final class IconTokenView: NSView {
    private let plate = NSView()
    private let imageView = NSImageView()
    private let miniHost = NSView()
    private var minis: [NSImageView] = []
    private let titleField = NSTextField(labelWithString: "")
    private let focusRing = NSView()

    var iconSide: CGFloat = 64
    var itemRef: String = ""

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        plate.wantsLayer = true
        plate.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.18).cgColor
        plate.layer?.cornerCurve = .continuous
        addSubview(plate)

        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.imageAlignment = .alignCenter
        imageView.wantsLayer = true
        imageView.layer?.contentsGravity = .resizeAspect
        imageView.layer?.magnificationFilter = .trilinear
        addSubview(imageView)
        addSubview(miniHost)

        titleField.alignment = .center
        titleField.lineBreakMode = .byTruncatingTail
        titleField.maximumNumberOfLines = 1
        titleField.textColor = .white
        titleField.font = .systemFont(ofSize: 13)
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.55)
        shadow.shadowOffset = NSSize(width: 0, height: -0.5)
        shadow.shadowBlurRadius = 2
        titleField.shadow = shadow
        titleField.drawsBackground = false
        titleField.isBezeled = false
        titleField.isEditable = false
        titleField.isSelectable = false
        addSubview(titleField)

        focusRing.wantsLayer = true
        focusRing.layer?.borderColor = NSColor.white.withAlphaComponent(0.9).cgColor
        focusRing.layer?.borderWidth = 2
        focusRing.layer?.cornerCurve = .continuous
        focusRing.isHidden = true
        addSubview(focusRing)

        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func configure(
        title: String,
        icon: NSImage?,
        folderIcons: [NSImage],
        tip: String?,
        accessibility: String,
        focused: Bool,
        pressed: Bool,
        merging: Bool
    ) {
        toolTip = tip
        setAccessibilityLabel(accessibility)
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 2
        shadow.shadowOffset = .zero
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.75)
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byTruncatingTail
        titleField.attributedStringValue = NSAttributedString(
            string: title,
            attributes: [
                .font: NSFont.systemFont(ofSize: 13),
                .foregroundColor: NSColor.white,
                .shadow: shadow,
                .paragraphStyle: style,
            ]
        )
        let isFolder = icon == nil && !folderIcons.isEmpty || (icon == nil && title.isEmpty == false && folderIcons.isEmpty && icon == nil)
        imageView.image = icon
        imageView.isHidden = icon == nil
        imageView.alphaValue = pressed ? 0.72 : 1
        plate.isHidden = !folderIcons.isEmpty ? false : true
        if folderIcons.isEmpty && icon == nil {
            plate.isHidden = false
        }
        if icon != nil {
            plate.isHidden = true
        }
        miniHost.isHidden = folderIcons.isEmpty
        layoutMinis(folderIcons)
        focusRing.isHidden = !focused
        focusRing.layer?.borderColor = merging
            ? NSColor.white.cgColor
            : NSColor.white.withAlphaComponent(0.9).cgColor
        if merging { focusRing.isHidden = false }
        needsLayout = true
        _ = isFolder
    }

    func applyDisplayScale(_ scale: CGFloat) {
        let resolved = scale > 0 ? scale : 2
        layer?.contentsScale = resolved
        imageView.layer?.contentsScale = resolved
        plate.layer?.contentsScale = resolved
        for view in minis {
            view.layer?.contentsScale = resolved
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        applyDisplayScale(window?.backingScaleFactor ?? 2)
    }

    override func layout() {
        super.layout()
        applyDisplayScale(window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2)
        guard bounds.width >= 16, bounds.height >= 16, iconSide.isFinite, iconSide > 1 else { return }
        let side = min(iconSide, bounds.width, bounds.height - 18)
        guard side >= 8 else { return }
        let iconRect = CGRect(x: (bounds.width - side) / 2, y: bounds.height - side, width: side, height: side)
        imageView.frame = iconRect
        plate.frame = Self.finiteInset(iconRect, dx: 2, dy: 2)
        plate.layer?.cornerRadius = plate.bounds.width * 0.22
        miniHost.frame = Self.finiteInset(iconRect, dx: side * 0.16, dy: side * 0.16)
        layoutMiniFrames()
        titleField.frame = CGRect(x: 2, y: 0, width: max(0, bounds.width - 4), height: 16)
        focusRing.frame = iconRect.insetBy(dx: -4, dy: -4)
        focusRing.layer?.cornerRadius = 14
    }

    private static func finiteInset(_ rect: CGRect, dx: CGFloat, dy: CGFloat) -> CGRect {
        let inset = rect.insetBy(dx: dx, dy: dy)
        guard !inset.isNull, inset.width.isFinite, inset.height.isFinite, inset.width > 0, inset.height > 0 else {
            return rect
        }
        return inset
    }

    private func layoutMinis(_ icons: [NSImage]) {
        while minis.count < icons.count {
            let view = NSImageView()
            view.imageScaling = .scaleProportionallyDown
            view.wantsLayer = true
            miniHost.addSubview(view)
            minis.append(view)
        }
        for (index, view) in minis.enumerated() {
            if index < icons.count {
                view.isHidden = false
                view.image = icons[index]
            } else {
                view.isHidden = true
                view.image = nil
            }
        }
    }

    private func layoutMiniFrames() {
        let visible = minis.filter { !$0.isHidden }
        guard !visible.isEmpty else { return }
        let columns = 3
        let rows = 3
        let gap: CGFloat = 3
        let cellW = (miniHost.bounds.width - gap * CGFloat(columns - 1)) / CGFloat(columns)
        let cellH = (miniHost.bounds.height - gap * CGFloat(rows - 1)) / CGFloat(rows)
        guard cellW > 1, cellH > 1 else { return }
        for (index, view) in minis.enumerated() where !view.isHidden {
            let row = index / columns
            let col = index % columns
            let y = miniHost.bounds.height - CGFloat(row + 1) * cellH - CGFloat(row) * gap
            view.frame = CGRect(x: CGFloat(col) * (cellW + gap), y: y, width: cellW, height: cellH)
        }
    }
}
