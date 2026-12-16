import AppKit
import GrabPadCore

struct PageItem: Equatable {
    var ref: String
    var title: String
    var isFolder: Bool
    var tip: String?
    var accessibility: String
    var previewRefs: [String]
}

struct LaunchpadModel: Equatable {
    var rootItems: [PageItem] = []
    var rootPage = 0
    var rootColumns = 7
    var rootRows = 5
    var folderItems: [PageItem]?
    var folderPage = 0
    var folderID: String?
    var folderTitle: String?
    var searchText = ""
    var isSearching = false
    var emptyMessage: String?
    var focusIndex: Int?
    var showFocusRing = false
    var dragEnabled = true
}

enum LaunchpadAction {
    case background
    case outsideFolder
    case activate(String)
    case openFolder(String)
    case selectPage(Int)
    case stepPage(Int)
    case searchChanged(String)
    case place(ref: String, folderID: String?, index: Int)
    case merge(dragged: String, onto: String)
    case addToFolder(ref: String, folderID: String)
    case rename(id: String, name: String)
    case escape
    case moveFocus(FocusMove)
    case launchFocused
}

final class LaunchpadRootView: NSView, NSTextFieldDelegate, NSSearchFieldDelegate {
    var onAction: ((LaunchpadAction) -> Void)?
    var imageForRef: ((String) -> NSImage?)?

    private(set) var model = LaunchpadModel()
    private var suppress = false
    private var rootSlide: CGFloat = 0
    private var folderSlide: CGFloat = 0
    private var rootGrid = CGRect.zero
    private var rootStride: CGFloat = 0
    private var rootIcon: CGFloat = 96
    private var folderGrid = CGRect.zero
    private var folderPanelDesign = CGRect.zero
    private var dotsDesign = CGRect.zero
    private var contentDesign = CGRect.zero

    private let effect = NSVisualEffectView()
    private let wallpaper = NSImageView()
    private let dim = NSView()
    private let rootClip = NSView()
    private let rootCanvas = NSView()
    private let edgeFade = CAGradientLayer()
    private let emptyLabel = NSTextField(labelWithString: "")
    private let searchPlate = NSVisualEffectView()
    private let search = NSTextField()
    private let caption = SearchCaption()
    private let clearButton = NSButton()
    private let dots = PageDotsView()
    private let folderDim = NSView()
    private let folderPanel = NSVisualEffectView()
    private let folderName = NSTextField()
    private let folderClip = NSView()
    private let folderCanvas = NSView()
    private var rootTokens: [IconTokenView] = []
    private var folderTokens: [IconTokenView] = []
    private var drag: Drag?
    private var pressedRef: String?
    private var downDesign = CGPoint.zero
    private var moved = false
    private var swipeTracking = false
    private var swipeAccum: CGFloat = 0
    private var scrollVelocity: CGFloat = 0
    private var lastMoveTime: CFTimeInterval = 0
    private var swipeAxis: Axis?
    private var swipeDiscrete = false
    private var dwellTask: Task<Void, Never>?
    private var edgeTask: Task<Void, Never>?
    private let slideClock = FrameClock()
    private let folderClock = FrameClock()
    private var slideValue: CGFloat = 0
    private var slideVelocity: CGFloat = 0
    private var slideTarget: CGFloat = 0
    private var slideCompletion: (() -> Void)?
    private var pagesNeedLayout = true
    private var displayedFolderID: String?

    private enum Axis { case horizontal, vertical }

    private struct Drag {
        var ref: String
        var isFolder: Bool
        var proxy: NSImageView
        var hoverRef: String?
        var mergeArmed = false
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        effect.material = .underWindowBackground
        effect.blendingMode = .behindWindow
        effect.state = .active
        addSubview(effect)

        wallpaper.imageScaling = .scaleAxesIndependently
        wallpaper.imageAlignment = .alignCenter
        addSubview(wallpaper)

        dim.wantsLayer = true
        dim.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.32).cgColor
        addSubview(dim)

        rootClip.wantsLayer = true
        rootClip.layer?.masksToBounds = true
        rootCanvas.wantsLayer = true
        rootClip.addSubview(rootCanvas)
        addSubview(rootClip)

        emptyLabel.alignment = .center
        emptyLabel.textColor = .white
        emptyLabel.font = .systemFont(ofSize: 18, weight: .medium)
        emptyLabel.isHidden = true
        addSubview(emptyLabel)

        searchPlate.material = .hudWindow
        searchPlate.blendingMode = .withinWindow
        searchPlate.state = .active
        searchPlate.wantsLayer = true
        searchPlate.layer?.cornerRadius = 14
        searchPlate.layer?.cornerCurve = .continuous
        searchPlate.layer?.masksToBounds = true
        searchPlate.layer?.borderWidth = 0.5
        searchPlate.layer?.borderColor = NSColor.white.withAlphaComponent(0.42).cgColor
        addSubview(searchPlate)

        search.cell = CenteredTextFieldCell(textCell: "")
        search.placeholderString = ""
        search.isEditable = true
        search.isSelectable = true
        search.alignment = .left
        search.cell?.usesSingleLineMode = true
        search.cell?.isScrollable = true
        search.cell?.lineBreakMode = .byTruncatingTail
        search.focusRingType = .none
        search.font = .systemFont(ofSize: 13)
        search.textColor = .white
        search.appearance = NSAppearance(named: .darkAqua)
        search.isBezeled = false
        search.isBordered = false
        search.drawsBackground = false
        search.delegate = self
        addSubview(search)
        addSubview(caption)

        clearButton.isBordered = false
        clearButton.bezelStyle = .inline
        clearButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Clear")
        clearButton.contentTintColor = NSColor.white.withAlphaComponent(0.72)
        clearButton.target = self
        clearButton.action = #selector(clearSearch)
        clearButton.isHidden = true
        addSubview(clearButton)

        addSubview(dots)

        folderDim.wantsLayer = true
        folderDim.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.42).cgColor
        folderDim.isHidden = true
        addSubview(folderDim)

        folderPanel.material = .hudWindow
        folderPanel.blendingMode = .withinWindow
        folderPanel.state = .active
        folderPanel.wantsLayer = true
        folderPanel.layer?.cornerRadius = 18
        folderPanel.layer?.cornerCurve = .continuous
        folderPanel.layer?.borderWidth = 1
        folderPanel.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        folderPanel.isHidden = true
        folderClip.wantsLayer = true
        folderClip.layer?.masksToBounds = true
        folderPanel.addSubview(folderClip)
        folderClip.addSubview(folderCanvas)
        addSubview(folderPanel)

        folderName.isEditable = true
        folderName.isSelectable = true
        folderName.isBezeled = false
        folderName.drawsBackground = false
        folderName.alignment = .center
        folderName.font = .systemFont(ofSize: 15, weight: .semibold)
        folderName.textColor = .white
        folderName.focusRingType = .none
        let nameShadow = NSShadow()
        nameShadow.shadowColor = NSColor.black.withAlphaComponent(0.45)
        nameShadow.shadowOffset = NSSize(width: 0, height: -0.5)
        nameShadow.shadowBlurRadius = 2
        folderName.shadow = nameShadow
        folderName.delegate = self
        folderName.isHidden = true
        addSubview(folderName)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { false }

    var isDragging: Bool { drag != nil }
    var isRenaming: Bool { folderName.currentEditor() != nil }
    var isComposing: Bool {
        if let editor = window?.fieldEditor(false, for: search) as? NSTextView, editor.hasMarkedText() { return true }
        if let editor = window?.fieldEditor(false, for: folderName) as? NSTextView, editor.hasMarkedText() { return true }
        return false
    }

    func apply(model: LaunchpadModel) {
        let folderChanged = model.folderID != displayedFolderID
        self.model = model
        if search.stringValue != model.searchText, search.currentEditor() == nil {
            suppress = true
            search.stringValue = model.searchText
            suppress = false
        }
        if folderName.currentEditor() == nil {
            folderName.stringValue = model.folderTitle ?? ""
        }
        emptyLabel.stringValue = model.emptyMessage ?? ""
        emptyLabel.isHidden = model.emptyMessage == nil
        updateCaption()
        ensureTokens(root: model.rootItems.count, folder: model.folderItems?.count ?? 0)
        pagesNeedLayout = true
        needsLayout = true
        if folderChanged, model.folderID != nil {
            displayedFolderID = model.folderID
            DispatchQueue.main.async { [weak self] in
                self?.animateFolderOpen()
            }
        } else if model.folderID == nil {
            displayedFolderID = nil
        }
    }

    func setWallpaper(_ image: NSImage?) {
        wallpaper.image = image
        wallpaper.isHidden = image == nil
    }

    func applyReveal(progress: CGFloat, reduceMotion: Bool, reduceTransparency: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        wallpaper.alphaValue = reduceTransparency ? 0 : progress
        dim.layer?.backgroundColor = NSColor.black.withAlphaComponent(reduceTransparency ? 0.72 : 0.18).cgColor
        dim.alphaValue = progress
        let scale = reduceMotion ? 1 : (1.08 - 0.08 * progress)
        rootClip.layer?.transform = CATransform3DMakeScale(scale, scale, 1)
        rootClip.alphaValue = model.folderID == nil ? progress : max(0.35, progress * 0.45)
        searchPlate.alphaValue = progress
        search.alphaValue = progress
        caption.alphaValue = progress
        clearButton.alphaValue = progress
        dots.alphaValue = progress
        emptyLabel.alphaValue = progress
        folderPanel.alphaValue = progress
        folderName.alphaValue = progress
        folderDim.alphaValue = model.folderID == nil ? 0 : progress
        CATransaction.commit()
    }

    func focusSearch() {
        window?.makeFirstResponder(search)
        centerSearchEditor()
    }

    func setSearchTextQuiet(_ text: String) {
        suppress = true
        search.stringValue = text
        suppress = false
        updateCaption()
    }

    func beginRename() {
        guard model.folderID != nil else { return }
        window?.makeFirstResponder(folderName)
        folderName.currentEditor()?.selectAll(nil)
    }

    func cancelInteraction() {
        dwellTask?.cancel()
        dwellTask = nil
        edgeTask?.cancel()
        edgeTask = nil
        drag?.proxy.removeFromSuperview()
        drag = nil
        pressedRef = nil
        for token in rootTokens + folderTokens {
            token.alphaValue = 1
        }
        if isRenaming {
            suppress = true
            folderName.stringValue = model.folderTitle ?? ""
            suppress = false
            window?.makeFirstResponder(search)
        }
    }

    override func layout() {
        super.layout()
        effect.frame = bounds
        wallpaper.frame = bounds
        dim.frame = bounds
        folderDim.frame = bounds
        contentDesign = Self.contentRect(for: self)
        let metrics = GridMetrics.compute(contentSize: contentDesign.size)
        rootIcon = metrics.iconSize
        let bandTop = contentDesign.minY + metrics.topReserve
        let bandHeight = contentDesign.height - metrics.topReserve - metrics.bottomReserve
        rootGrid = CGRect(
            x: contentDesign.midX - metrics.gridSize.width / 2,
            y: bandTop + max(0, (bandHeight - metrics.gridSize.height) / 2),
            width: metrics.gridSize.width,
            height: metrics.gridSize.height
        )
        // The model may have been built with these columns; if the view's metrics differ,
        // still draw with the model's page shape so indexes stay aligned.
        let columns = max(1, model.rootColumns)
        let rows = max(1, model.rootRows)
        if columns == metrics.columns, rows == metrics.rows {
            rootIcon = metrics.iconSize
        }
        let clipDesign = CGRect(x: 0, y: rootGrid.minY, width: bounds.width, height: rootGrid.height)
        place(rootClip, design: clipDesign)
        rootStride = max(rootClip.bounds.width, 1)
        updateEdgeFade()
        applyDisplayScale()
        // Pages are a full screen apart. The grid stays centered inside each
        // screen, so the next page is off-screen until the swipe starts.
        layoutCanvas(rootCanvas, pageWidth: rootStride, pageHeight: rootGrid.height, slide: rootSlide, originX: 0)
        if pagesNeedLayout {
            placePages(
                items: model.rootItems,
                page: model.rootPage,
                columns: columns,
                rows: rows,
                icon: rootIcon,
                grid: rootGrid.size,
                stride: rootStride,
                inset: rootGrid.minX,
                tokens: &rootTokens,
                canvas: rootCanvas,
                focus: model.folderItems == nil ? model.focusIndex : nil
            )
        }
        layoutChrome(metrics: metrics)
        layoutFolder()
        pagesNeedLayout = false
        fadeDraggedToken()
        let pages = activePageCount
        dots.count = pages
        dots.index = min(activePage, max(0, pages - 1))
        setAccessibilityLabel(Copy.pageLabel(page: activePage + 1, count: pages))
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        if hit === search || hit.isDescendant(of: search) { return hit }
        if hit === clearButton || hit.isDescendant(of: clearButton) { return hit }
        if hit === folderName || hit.isDescendant(of: folderName) { return hit }
        return self
    }

    override func mouseDown(with event: NSEvent) {
        let point = designPoint(event)
        downDesign = point
        moved = false
        pressedRef = nil
        if model.folderID != nil, !folderPanelDesign.contains(point), !folderName.frame.contains(appKitPoint(point)) {
            let nameDesign = designRect(folderName.frame)
            if !nameDesign.contains(point) {
                onAction?(.outsideFolder)
                return
            }
        }
        if designRect(searchPlate.frame).contains(point) || designRect(clearButton.frame).contains(point) { return }
        if let page = dotIndex(at: point) {
            onAction?(.selectPage(page))
            return
        }
        if let hit = iconHit(at: point) {
            pressedRef = hit.item.ref
            token(for: hit.item.ref)?.configurePressed(true)
            return
        }
        if model.folderID == nil {
            onAction?(.background)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let point = designPoint(event)
        guard let pressedRef else { return }
        if hypot(point.x - downDesign.x, point.y - downDesign.y) < 6 { return }
        guard model.dragEnabled else { return }
        if drag == nil {
            beginDrag(ref: pressedRef)
        }
        moved = true
        updateDrag(design: point, appKit: convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) {
        let point = designPoint(event)
        if let drag, moved {
            commitDrag(drag, at: point)
        } else if let pressedRef, let item = item(ref: pressedRef) {
            if item.isFolder {
                onAction?(.openFolder(LayoutBoard.folderID(item.ref) ?? item.ref))
            } else {
                onAction?(.activate(item.ref))
            }
        }
        clearDrag()
        pressedRef = nil
    }

    override func scrollWheel(with event: NSEvent) {
        if !event.momentumPhase.isEmpty { return }
        if drag != nil { return }
        let preciseX = event.hasPreciseScrollingDeltas ? event.scrollingDeltaX : event.deltaX * 12
        let preciseY = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.deltaY * 12
        if event.phase.contains(.began) || (event.phase.isEmpty && !swipeTracking) {
            slideClock.stop()
            swipeTracking = true
            swipeAccum = 0
            scrollVelocity = 0
            lastMoveTime = 0
            swipeAxis = event.phase.isEmpty ? .horizontal : nil
            swipeDiscrete = event.phase.isEmpty
        }
        guard swipeTracking else { return }
        if swipeAxis == nil {
            if abs(preciseX) < 0.2 && abs(preciseY) < 0.2 { return }
            swipeAxis = abs(preciseX) >= abs(preciseY) ? .horizontal : .vertical
        }
        if swipeAxis == .vertical {
            if event.phase.contains(.ended) || event.phase.contains(.cancelled) || swipeDiscrete {
                swipeTracking = false
            }
            return
        }
        swipeAccum += preciseX
        if abs(preciseX) > 0.01 {
            let now = CACurrentMediaTime()
            if lastMoveTime > 0 {
                let dt = now - lastMoveTime
                if dt > 0.001 && dt < 0.08 {
                    scrollVelocity = preciseX / CGFloat(dt)
                }
            }
            lastMoveTime = now
        }
        let page = activePage
        let pages = activePageCount
        let width = activeStride
        let blocked = (page == 0 && swipeAccum > 0) || (page >= pages - 1 && swipeAccum < 0)
        let visual = blocked ? swipeAccum * 0.3 : min(max(swipeAccum, -width), width)
        setSlide(visual)
        if event.phase.contains(.ended) || event.phase.contains(.cancelled) || swipeDiscrete {
            swipeTracking = false
            finishSwipe(accum: swipeAccum, discrete: swipeDiscrete)
        }
    }

    func controlTextDidChange(_ obj: Notification) {
        guard !suppress, (obj.object as? NSTextField) === search else { return }
        updateCaption()
        onAction?(.searchChanged(search.stringValue))
    }

    func controlTextDidBeginEditing(_ obj: Notification) {
        centerSearchEditor()
        updateCaption()
    }
    func controlTextDidEndEditing(_ obj: Notification) {
        updateCaption()
        guard !suppress, let field = obj.object as? NSTextField, field === folderName, let id = model.folderID else { return }
        onAction?(.rename(id: id, name: field.stringValue))
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if textView.hasMarkedText() { return false }
        if control === folderName {
            if selector == #selector(NSResponder.cancelOperation(_:)) {
                suppress = true
                folderName.stringValue = model.folderTitle ?? ""
                suppress = false
                window?.makeFirstResponder(search)
                return true
            }
            if selector == #selector(NSResponder.insertNewline(_:)) {
                window?.makeFirstResponder(search)
                return true
            }
            return false
        }
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            onAction?(.escape)
            return true
        }
        if selector == #selector(NSResponder.insertNewline(_:)) {
            onAction?(.launchFocused)
            return true
        }
        if selector == #selector(NSResponder.moveLeft(_:)) {
            onAction?(.moveFocus(.left)); return true
        }
        if selector == #selector(NSResponder.moveRight(_:)) {
            onAction?(.moveFocus(.right)); return true
        }
        if selector == #selector(NSResponder.moveUp(_:)) {
            onAction?(.moveFocus(.up)); return true
        }
        if selector == #selector(NSResponder.moveDown(_:)) {
            onAction?(.moveFocus(.down)); return true
        }
        let command = NSApp.currentEvent?.modifierFlags.contains(.command) == true
        if command, selector == #selector(NSResponder.moveToBeginningOfLine(_:)) {
            onAction?(.stepPage(-1)); return true
        }
        if command, selector == #selector(NSResponder.moveToEndOfLine(_:)) {
            onAction?(.stepPage(1)); return true
        }
        return false
    }

    private var activeItems: [PageItem] { model.folderItems ?? model.rootItems }
    private var activePage: Int { model.folderItems == nil ? model.rootPage : model.folderPage }
    private var activeColumns: Int { model.folderItems == nil ? model.rootColumns : 5 }
    private var activeRows: Int { model.folderItems == nil ? model.rootRows : 3 }
    private var activeGrid: CGRect { model.folderItems == nil ? rootGrid : folderGrid }
    /// Distance between pages. Root pages are one screen apart; a folder page is the panel width.
    private var activeStride: CGFloat {
        if model.folderItems == nil {
            return rootStride > 1 ? rootStride : max(rootGrid.width, 1)
        }
        let width = folderClip.bounds.width
        return width > 1 ? width : max(folderGrid.width, 1)
    }
    private var activePageCount: Int {
        Paging.pageCount(itemCount: activeItems.count, pageSize: max(1, activeColumns * activeRows))
    }

    private func finishSwipe(accum: CGFloat, discrete: Bool) {
        let width = max(activeStride, 1)
        let threshold: CGFloat = discrete ? 0.5 : max(70, min(180, width * 0.12))
        let destination = Paging.turn(
            deltaX: accum,
            threshold: threshold,
            page: activePage,
            pageCount: activePageCount
        )
        let target: CGFloat = destination == activePage ? 0 : (destination > activePage ? -width : width)
        animateSlide(to: target) { [weak self] in
            guard let self else { return }
            if self.model.folderItems == nil {
                self.rootSlide = 0
            } else {
                self.folderSlide = 0
            }
            if destination != self.activePage {
                self.onAction?(.selectPage(destination))
            } else {
                self.pagesNeedLayout = true
                self.needsLayout = true
            }
            self.layoutSubtreeIfNeeded()
        }
    }

    private func setSlide(_ value: CGFloat) {
        if model.folderItems == nil {
            rootSlide = value
        } else {
            folderSlide = value
        }
        applyActiveSlide()
    }

    private func animateSlide(to target: CGFloat, completion: @escaping () -> Void) {
        slideClock.stop()
        let folder = model.folderItems != nil
        slideValue = folder ? folderSlide : rootSlide
        slideTarget = target
        if CACurrentMediaTime() - lastMoveTime > 0.09 { scrollVelocity = 0 }
        slideVelocity = min(2800, max(-2800, scrollVelocity))
        scrollVelocity = 0
        slideCompletion = completion
        slideClock.onFrame = { [weak self] in
            self?.stepSlide()
        }
        slideClock.start()
        stepSlide()
    }

    private func stepSlide() {
        let settled = Motion.spring(
            value: &slideValue,
            velocity: &slideVelocity,
            target: slideTarget,
            delta: slideClock.delta
        )
        setSlide(slideValue)
        guard settled else { return }
        slideClock.stop()
        let done = slideCompletion
        slideCompletion = nil
        done?()
    }

    private func beginDrag(ref: String) {
        guard let item = item(ref: ref) else { return }
        let side = model.folderItems == nil ? rootIcon : 64
        let proxy = NSImageView(frame: CGRect(x: 0, y: 0, width: side, height: side))
        proxy.imageScaling = .scaleProportionallyUpOrDown
        if item.isFolder {
            proxy.image = NSImage(systemSymbolName: "folder.fill", accessibilityDescription: nil)
            proxy.contentTintColor = .white
        } else {
            proxy.image = imageForRef?(ref)
        }
        addSubview(proxy)
        drag = Drag(ref: ref, isFolder: item.isFolder, proxy: proxy)
        fadeDraggedToken()
    }

    private func updateDrag(design: CGPoint, appKit: CGPoint) {
        guard var session = drag else { return }
        let side = session.proxy.frame.width
        session.proxy.frame = CGRect(x: appKit.x - side / 2, y: appKit.y - side / 2, width: side, height: side)
        let grid = activeGrid
        let onEdge = design.y >= grid.minY && design.y <= grid.maxY
            && (design.x < grid.minX + 32 || design.x > grid.maxX - 32)
        if onEdge {
            if edgeTask == nil {
                let delta = design.x < grid.midX ? -1 : 1
                edgeTask = Task { @MainActor [weak self] in
                    while !Task.isCancelled {
                        try? await Task.sleep(nanoseconds: 500_000_000)
                        if Task.isCancelled { return }
                        self?.onAction?(.stepPage(delta))
                    }
                }
            }
        } else {
            edgeTask?.cancel()
            edgeTask = nil
        }
        let hover = iconHit(at: design)
        let hoverRef = hover?.item.ref == session.ref ? nil : hover?.item.ref
        let hoverIsFolder = hover?.item.isFolder == true && hover?.inIcon == true
        let hoverIsMerge = hover?.item.isFolder == false && hover?.inIcon == true && model.folderItems == nil && !session.isFolder
        if hoverRef != session.hoverRef || (!hoverIsMerge && !hoverIsFolder) {
            session.hoverRef = (hoverIsFolder || hoverIsMerge) ? hoverRef : nil
            session.mergeArmed = false
            dwellTask?.cancel()
            if let hovered = session.hoverRef {
                let opensFolder = hoverIsFolder
                let delay: UInt64 = opensFolder ? 600_000_000 : 400_000_000
                dwellTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: delay)
                    if Task.isCancelled { return }
                    self?.dwell(ref: hovered, openFolder: opensFolder)
                }
            }
        }
        drag = session
        refreshMergeRing()
    }

    private func dwell(ref: String, openFolder: Bool) {
        guard drag?.hoverRef == ref else { return }
        if openFolder {
            onAction?(.openFolder(LayoutBoard.folderID(ref) ?? ref))
        } else {
            drag?.mergeArmed = true
            refreshMergeRing()
        }
    }

    private func commitDrag(_ session: Drag, at point: CGPoint) {
        if let folderID = model.folderID, folderPanelDesign.contains(point), !session.isFolder {
            let index = insertionIndex(at: point, items: model.folderItems ?? [], grid: folderGrid, columns: 5, rows: 3, page: model.folderPage, excluding: session.ref)
            onAction?(.place(ref: session.ref, folderID: folderID, index: index))
            return
        }
        if session.mergeArmed, let hover = session.hoverRef, !session.isFolder {
            onAction?(.merge(dragged: session.ref, onto: hover))
            return
        }
        if let hover = session.hoverRef, let folderID = LayoutBoard.folderID(hover), !session.isFolder {
            onAction?(.addToFolder(ref: session.ref, folderID: folderID))
            return
        }
        let index = insertionIndex(
            at: point,
            items: model.rootItems,
            grid: rootGrid,
            columns: model.rootColumns,
            rows: model.rootRows,
            page: model.rootPage,
            excluding: session.ref
        )
        onAction?(.place(ref: session.ref, folderID: nil, index: index))
    }

    private func clearDrag() {
        dwellTask?.cancel()
        dwellTask = nil
        edgeTask?.cancel()
        edgeTask = nil
        drag?.proxy.removeFromSuperview()
        drag = nil
        for token in rootTokens + folderTokens { token.alphaValue = 1 }
        refreshMergeRing()
    }

    private func fadeDraggedToken() {
        guard let ref = drag?.ref else { return }
        token(for: ref)?.alphaValue = 0.35
    }

    private func refreshMergeRing() {
        needsLayout = true
    }

    private func iconHit(at point: CGPoint) -> (item: PageItem, index: Int, inIcon: Bool)? {
        if model.folderItems != nil, folderPanelDesign.contains(point) {
            return hit(in: model.folderItems ?? [], page: model.folderPage, columns: 5, rows: 3, icon: 64, grid: folderGrid, point: point)
        }
        return hit(
            in: model.rootItems,
            page: model.rootPage,
            columns: model.rootColumns,
            rows: model.rootRows,
            icon: rootIcon,
            grid: rootGrid,
            point: point
        )
    }

    private func hit(
        in items: [PageItem],
        page: Int,
        columns: Int,
        rows: Int,
        icon: CGFloat,
        grid: CGRect,
        point: CGPoint
    ) -> (item: PageItem, index: Int, inIcon: Bool)? {
        guard grid.contains(point), columns > 0, rows > 0 else { return nil }
        let cellW = grid.width / CGFloat(columns)
        let cellH = grid.height / CGFloat(rows)
        let col = Int((point.x - grid.minX) / cellW)
        let row = Int((point.y - grid.minY) / cellH)
        guard col >= 0, col < columns, row >= 0, row < rows else { return nil }
        let local = row * columns + col
        let absolute = page * columns * rows + local
        guard items.indices.contains(absolute) else { return nil }
        let group = Self.groupRect(indexOnPage: local, columns: columns, cellSize: CGSize(width: cellW, height: cellH), icon: icon)
            .offsetBy(dx: grid.minX, dy: grid.minY)
        guard group.contains(point) else { return nil }
        let iconRect = CGRect(x: group.midX - icon / 2, y: group.minY, width: icon, height: icon).insetBy(dx: icon * 0.18, dy: icon * 0.18)
        return (items[absolute], absolute, iconRect.contains(point))
    }

    private func insertionIndex(
        at point: CGPoint,
        items: [PageItem],
        grid: CGRect,
        columns: Int,
        rows: Int,
        page: Int,
        excluding ref: String
    ) -> Int {
        let reduced = items.filter { $0.ref != ref }
        guard columns > 0, rows > 0, grid.width > 1 else { return reduced.count }
        let pageSize = columns * rows
        let cellW = grid.width / CGFloat(columns)
        let cellH = grid.height / CGFloat(rows)
        var col = Int((point.x - grid.minX) / max(cellW, 1))
        var row = Int((point.y - grid.minY) / max(cellH, 1))
        col = min(max(col, 0), columns - 1)
        row = min(max(row, 0), rows - 1)
        var local = row * columns + col
        let localX = point.x - grid.minX - CGFloat(col) * cellW
        if localX > cellW * 0.55 { local += 1 }
        var absolute = page * pageSize + local
        if let current = items.firstIndex(where: { $0.ref == ref }), current < absolute {
            absolute -= 1
        }
        return min(max(0, absolute), reduced.count)
    }

    private func item(ref: String) -> PageItem? {
        (model.folderItems ?? []).first { $0.ref == ref } ?? model.rootItems.first { $0.ref == ref }
    }

    private func token(for ref: String) -> IconTokenView? {
        (rootTokens + folderTokens).first { $0.itemRef == ref && !$0.isHidden }
    }

    private func ensureTokens(root: Int, folder: Int) {
        grow(&rootTokens, count: min(120, max(root, 45)), parent: rootCanvas)
        grow(&folderTokens, count: min(60, max(folder, 20)), parent: folderCanvas)
    }

    private func grow(_ tokens: inout [IconTokenView], count: Int, parent: NSView) {
        while tokens.count < count {
            let token = IconTokenView()
            parent.addSubview(token)
            tokens.append(token)
        }
    }

    private func layoutCanvas(_ canvas: NSView, pageWidth: CGFloat, pageHeight: CGFloat, slide: CGFloat, originX: CGFloat) {
        guard pageWidth > 1, pageHeight > 1 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        canvas.frame = CGRect(
            x: originX + slide - pageWidth,
            y: 0,
            width: pageWidth * 3,
            height: pageHeight
        )
        CATransaction.commit()
    }

    private func applyActiveSlide() {
        if model.folderItems == nil {
            layoutCanvas(rootCanvas, pageWidth: rootStride > 1 ? rootStride : rootGrid.width, pageHeight: rootGrid.height, slide: rootSlide, originX: 0)
        } else {
            layoutCanvas(
                folderCanvas,
                pageWidth: folderClip.bounds.width,
                pageHeight: folderClip.bounds.height,
                slide: folderSlide,
                originX: 0
            )
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        applyDisplayScale()
        needsLayout = true
    }

    /// Match layer rendering to the screen that currently holds the window.
    private func applyDisplayScale() {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        layer?.contentsScale = scale
        wallpaper.layer?.contentsScale = scale
        rootClip.layer?.contentsScale = scale
        edgeFade.contentsScale = scale
        for token in rootTokens + folderTokens {
            token.applyDisplayScale(scale)
        }
    }

    /// Soften the screen edges the way Launchpad does, so a sliding icon fades
    /// instead of being sliced by the window.
    private func updateEdgeFade() {
        let width = rootClip.bounds.width
        let height = rootClip.bounds.height
        guard width > 1, height > 1 else { return }
        // Stay inside the empty gutter so a resting page is fully opaque.
        // Icons only dissolve once a swipe carries them into that band.
        let gutter = max(0, rootGrid.minX)
        let fade = gutter > 8 ? min(96, gutter * 0.72) : min(36, width * 0.04)
        let stop = fade / width
        edgeFade.frame = rootClip.bounds
        edgeFade.startPoint = CGPoint(x: 0, y: 0.5)
        edgeFade.endPoint = CGPoint(x: 1, y: 0.5)
        let clear = NSColor.clear.cgColor
        let soft = NSColor.black.withAlphaComponent(0.35).cgColor
        let solid = NSColor.black.cgColor
        edgeFade.colors = [clear, soft, solid, solid, soft, clear]
        edgeFade.locations = [
            0,
            NSNumber(value: Double(stop * 0.42)),
            NSNumber(value: Double(stop)),
            NSNumber(value: Double(1 - stop)),
            NSNumber(value: Double(1 - stop * 0.42)),
            1,
        ]
        rootClip.layer?.mask = edgeFade
    }

    private func centerSearchEditor() {
        guard let editor = search.currentEditor() as? NSTextView else { return }
        editor.alignment = search.alignment
        editor.textContainerInset = .zero
        editor.textContainer?.lineFragmentPadding = 0
        let line = search.font?.boundingRectForFont.height ?? 16
        var frame = editor.frame
        frame.origin.y = floor((search.bounds.height - line) / 2)
        frame.size.height = line
        editor.frame = frame
    }

    private func placePages(
        items: [PageItem],
        page: Int,
        columns: Int,
        rows: Int,
        icon: CGFloat,
        grid: CGSize,
        stride: CGFloat,
        inset: CGFloat,
        tokens: inout [IconTokenView],
        canvas: NSView,
        focus: Int?
    ) {
        let pageSize = max(1, columns * rows)
        let pitch = stride > 1 ? stride : grid.width
        var slot = 0
        for offset in -1...1 {
            let pageIndex = page + offset
            let originX = CGFloat(offset + 1) * pitch + inset
            let slice = sliceItems(items, page: pageIndex, pageSize: pageSize)
            let cell = CGSize(width: grid.width / CGFloat(columns), height: grid.height / CGFloat(max(rows, 1)))
            for (local, item) in slice.enumerated() {
                if slot >= tokens.count { break }
                let token = tokens[slot]
                token.isHidden = false
                token.iconSide = icon
                token.itemRef = item.ref
                let group = Self.groupRect(indexOnPage: local, columns: columns, cellSize: cell, icon: icon)
                token.frame = CGRect(
                    x: originX + group.minX,
                    y: grid.height - group.maxY,
                    width: group.width,
                    height: group.height
                )
                let absolute = pageIndex * pageSize + local
                let icons = item.previewRefs.compactMap { imageForRef?($0) }
                token.configure(
                    title: item.title,
                    icon: item.isFolder ? nil : imageForRef?(item.ref),
                    folderIcons: item.isFolder ? icons : [],
                    tip: item.tip,
                    accessibility: item.accessibility,
                    focused: model.showFocusRing && focus == absolute,
                    pressed: pressedRef == item.ref && drag == nil,
                    merging: drag?.mergeArmed == true && drag?.hoverRef == item.ref
                )
                slot += 1
            }
        }
        for index in slot..<tokens.count {
            tokens[index].isHidden = true
            tokens[index].itemRef = ""
        }
        _ = canvas
    }

    private func sliceItems(_ items: [PageItem], page: Int, pageSize: Int) -> [PageItem] {
        guard page >= 0 else { return [] }
        let start = page * pageSize
        guard start < items.count else { return [] }
        return Array(items[start..<min(items.count, start + pageSize)])
    }

    private func layoutChrome(metrics: GridMetrics) {
        let searchRect = CGRect(x: contentDesign.midX - 110, y: contentDesign.minY + 24, width: 220, height: 28)
        place(searchPlate, design: searchRect)
        let font = NSFont.systemFont(ofSize: 13)
        let textWidth = (Copy.search as NSString).size(withAttributes: [.font: font]).width
        let textStart = (searchRect.width - (14 + 6 + textWidth)) / 2 + 20
        var field = searchRect
        if search.stringValue.isEmpty {
            search.alignment = .left
            field.origin.x += textStart
            field.size.width -= textStart + 10
        } else {
            search.alignment = .center
            field = searchRect.insetBy(dx: 12, dy: 0)
            if !clearButton.isHidden { field.size.width -= 16 }
        }
        place(search, design: field)
        place(caption, design: searchRect)
        place(clearButton, design: CGRect(x: searchRect.maxX - 22, y: searchRect.minY + 6, width: 16, height: 16))
        if search.currentEditor() != nil { centerSearchEditor() }
        let message = CGRect(x: rootGrid.minX, y: rootGrid.midY - 12, width: rootGrid.width, height: 24)
        place(emptyLabel, design: message)
        let count = activePageCount
        let width = max(16, CGFloat(max(count - 1, 0)) * 16 + 8)
        let dotsRect: CGRect
        if model.folderItems != nil {
            dotsRect = CGRect(x: folderPanelDesign.midX - width / 2, y: folderPanelDesign.maxY + 14, width: width, height: 16)
        } else {
            dotsRect = CGRect(x: rootGrid.midX - width / 2, y: rootGrid.maxY + 16, width: width, height: 16)
        }
        dotsDesign = dotsRect
        place(dots, design: dotsRect)
        _ = metrics
    }

    private func layoutFolder() {
        let open = model.folderItems != nil
        folderDim.isHidden = !open
        folderPanel.isHidden = !open
        folderName.isHidden = !open
        guard open else { return }
        let panel = CGRect(width: 5 * 112 + 40, height: 3 * 108 + 36)
        folderPanelDesign = CGRect(
            x: contentDesign.midX - panel.width / 2,
            y: contentDesign.midY - panel.height / 2 - 8,
            width: panel.width,
            height: panel.height
        )
        place(folderPanel, design: folderPanelDesign)
        let name = CGRect(x: folderPanelDesign.minX, y: folderPanelDesign.minY - 34, width: folderPanelDesign.width, height: 26)
        place(folderName, design: name)
        let inset = folderPanelDesign.insetBy(dx: 20, dy: 18)
        folderGrid = inset
        let clipBounds = folderPanel.bounds.insetBy(dx: 20, dy: 18)
        if !clipBounds.isNull, clipBounds.width > 1, clipBounds.height > 1 {
            folderClip.frame = clipBounds
        }
        layoutCanvas(
            folderCanvas,
            pageWidth: folderClip.bounds.width,
            pageHeight: folderClip.bounds.height,
            slide: folderSlide,
            originX: 0
        )
        if pagesNeedLayout {
            placePages(
                items: model.folderItems ?? [],
                page: model.folderPage,
                columns: 5,
                rows: 3,
                icon: 64,
                grid: folderClip.bounds.size,
                stride: folderClip.bounds.width,
                inset: 0,
                tokens: &folderTokens,
                canvas: folderCanvas,
                focus: model.focusIndex
            )
        }
    }

    private func animateFolderOpen() {
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        guard !reduce else { return }
        let final = folderPanel.frame
        guard let ref = model.folderID, let token = token(for: "folder:\(ref)") else { return }
        let start = token.convert(token.bounds, to: self)
        folderClock.stop()
        let began = CACurrentMediaTime()
        folderDim.alphaValue = 0
        folderClock.onFrame = { [weak self] in
            guard let self else { return }
            let u = Motion.easeOut(min(1, (CACurrentMediaTime() - began) / 0.2))
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.folderPanel.frame = CGRect(
                x: start.minX + (final.minX - start.minX) * u,
                y: start.minY + (final.minY - start.minY) * u,
                width: start.width + (final.width - start.width) * u,
                height: start.height + (final.height - start.height) * u
            )
            self.folderPanel.alphaValue = 0.2 + 0.8 * u
            self.folderDim.alphaValue = u
            self.folderName.alphaValue = u
            CATransaction.commit()
            if u >= 1 {
                self.folderClock.stop()
                self.needsLayout = true
            }
        }
        folderClock.start()
    }

    private func dotIndex(at point: CGPoint) -> Int? {
        guard dots.count > 1, dotsDesign.contains(point) else { return nil }
        let spacing: CGFloat = 16
        let total = CGFloat(dots.count - 1) * spacing
        let start = dotsDesign.midX - total / 2
        var best: Int?
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for index in 0..<dots.count {
            let distance = abs(point.x - (start + CGFloat(index) * spacing))
            if distance < bestDistance && distance < 12 {
                bestDistance = distance
                best = index
            }
        }
        return best
    }

    @objc private func clearSearch() {
        suppress = true
        search.stringValue = ""
        suppress = false
        updateCaption()
        onAction?(.searchChanged(""))
        window?.makeFirstResponder(search)
    }

    private func updateCaption() {
        let empty = search.stringValue.isEmpty
        caption.isHidden = !empty
        clearButton.isHidden = empty
    }

    private func designPoint(_ event: NSEvent) -> CGPoint {
        let point = convert(event.locationInWindow, from: nil)
        return CGPoint(x: point.x, y: bounds.height - point.y)
    }

    private func appKitPoint(_ design: CGPoint) -> CGPoint {
        CGPoint(x: design.x, y: bounds.height - design.y)
    }

    private func designRect(_ frame: CGRect) -> CGRect {
        CGRect(x: frame.minX, y: bounds.height - frame.maxY, width: frame.width, height: frame.height)
    }

    private func place(_ view: NSView, design: CGRect) {
        guard Self.isFinite(design) else { return }
        let frame = CGRect(
            x: design.minX,
            y: bounds.height - design.maxY,
            width: design.width,
            height: design.height
        )
        guard Self.isFinite(frame) else { return }
        view.frame = frame
    }

    private static func groupRect(indexOnPage: Int, columns: Int, cellSize: CGSize, icon: CGFloat) -> CGRect {
        let row = indexOnPage / max(columns, 1)
        let col = indexOnPage % max(columns, 1)
        let cell = CGRect(
            x: CGFloat(col) * cellSize.width,
            y: CGFloat(row) * cellSize.height,
            width: cellSize.width,
            height: cellSize.height
        )
        let groupH = icon + 5 + 16
        let y = cell.minY + max(0, (cell.height - groupH) / 2)
        return CGRect(x: cell.minX, y: y, width: cell.width, height: groupH)
    }

    private static func isFinite(_ rect: CGRect) -> Bool {
        rect.minX.isFinite && rect.minY.isFinite && rect.width.isFinite && rect.height.isFinite
    }

    private static func contentRect(for view: NSView) -> CGRect {
        guard let window = view.window, let screen = window.screen else {
            return CGRect(origin: .zero, size: view.bounds.size).insetBy(dx: 0, dy: 0)
        }
        let safe = screen.safeAreaInsets
        let metrics = ScreenMetrics(
            frame: screen.frame,
            visibleFrame: screen.visibleFrame,
            safeArea: Insets(top: safe.top, left: safe.left, bottom: safe.bottom, right: safe.right)
        )
        return ScreenLayout.contentRect(screen: metrics, windowFrame: window.frame, flippedHeight: view.bounds.height)
    }
}

private extension IconTokenView {
    func configurePressed(_ pressed: Bool) {
        alphaValue = pressed ? 0.72 : 1
    }
}

private final class CenteredTextFieldCell: NSTextFieldCell {
    override func drawingRect(forBounds rect: NSRect) -> NSRect {
        Self.centered(rect, font: font)
    }

    override func titleRect(forBounds rect: NSRect) -> NSRect {
        drawingRect(forBounds: rect)
    }

    override func edit(withFrame rect: NSRect, in controlView: NSView, editor textObj: NSText, delegate: Any?, event: NSEvent?) {
        super.edit(withFrame: drawingRect(forBounds: rect), in: controlView, editor: textObj, delegate: delegate, event: event)
    }

    override func select(withFrame rect: NSRect, in controlView: NSView, editor textObj: NSText, delegate: Any?, start selStart: Int, length selLength: Int) {
        super.select(withFrame: drawingRect(forBounds: rect), in: controlView, editor: textObj, delegate: delegate, start: selStart, length: selLength)
    }

    private static func centered(_ rect: NSRect, font: NSFont?) -> NSRect {
        let line = ceil((font ?? .systemFont(ofSize: 13)).boundingRectForFont.height)
        var result = rect
        result.origin.y = floor(rect.origin.y + (rect.height - line) / 2)
        result.size.height = max(line, 1)
        return result
    }
}

private final class SearchCaption: NSView {
    private let icon = NSImageView()
    private let label = NSTextField(labelWithString: Copy.search)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        icon.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
        icon.contentTintColor = NSColor.white.withAlphaComponent(0.85)
        icon.imageScaling = .scaleProportionallyDown
        label.cell = CenteredTextFieldCell(textCell: Copy.search)
        label.stringValue = Copy.search
        label.textColor = NSColor.white.withAlphaComponent(0.8)
        label.font = .systemFont(ofSize: 13)
        label.alignment = .left
        label.isBezeled = false
        label.drawsBackground = false
        label.isEditable = false
        label.isSelectable = false
        addSubview(icon)
        addSubview(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        let font = NSFont.systemFont(ofSize: 13)
        let text = Copy.search as NSString
        let textSize = text.size(withAttributes: [.font: font])
        let line = font.boundingRectForFont.height
        let width = 14 + 6 + textSize.width
        let x = (bounds.width - width) / 2
        let mid = bounds.midY
        icon.frame = CGRect(x: x, y: mid - 7, width: 14, height: 14)
        label.frame = CGRect(x: x + 20, y: mid - line / 2, width: textSize.width + 4, height: line)
    }
}

private extension CGRect {
    init(width: CGFloat, height: CGFloat) {
        self.init(x: 0, y: 0, width: width, height: height)
    }
}
