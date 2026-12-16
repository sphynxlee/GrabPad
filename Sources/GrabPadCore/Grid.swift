import CoreGraphics
import Foundation

public struct Insets: Equatable, Sendable {
    public var top: CGFloat
    public var left: CGFloat
    public var bottom: CGFloat
    public var right: CGFloat

    public init(top: CGFloat, left: CGFloat, bottom: CGFloat, right: CGFloat) {
        self.top = top
        self.left = left
        self.bottom = bottom
        self.right = right
    }

    public static let zero = Insets(top: 0, left: 0, bottom: 0, right: 0)
}

public struct ScreenMetrics: Equatable, Sendable {
    public var frame: CGRect
    public var visibleFrame: CGRect
    public var safeArea: Insets

    public init(frame: CGRect, visibleFrame: CGRect, safeArea: Insets) {
        self.frame = frame
        self.visibleFrame = visibleFrame
        self.safeArea = safeArea
    }
}

public enum ScreenLayout {
    /// Content rect in top-left coordinates of a window whose frame matches `windowFrame`.
    /// Y grows downward. The rect is the intersection of `visibleFrame` and any safe-area
    /// inset that visibleFrame does not already include (menu bar, Dock, notch).
    public static func contentRect(
        screen: ScreenMetrics,
        windowFrame: CGRect,
        flippedHeight: CGFloat
    ) -> CGRect {
        let frame = screen.frame
        let visible = screen.visibleFrame
        let safe = screen.safeArea
        let extraTop = max(0, safe.top - (frame.maxY - visible.maxY))
        let extraBottom = max(0, safe.bottom - (visible.minY - frame.minY))
        let extraLeft = max(0, safe.left - (visible.minX - frame.minX))
        let extraRight = max(0, safe.right - (frame.maxX - visible.maxX))
        let width = max(0, visible.width - extraLeft - extraRight)
        let height = max(0, visible.height - extraTop - extraBottom)
        let global = CGRect(
            x: visible.minX + extraLeft,
            y: visible.minY + extraBottom,
            width: width,
            height: height
        )
        let x = global.minX - windowFrame.minX
        let yFromBottom = global.minY - windowFrame.minY
        let y = flippedHeight - yFromBottom - global.height
        return CGRect(x: x, y: y, width: global.width, height: global.height)
    }
}

public struct GridMetrics: Equatable, Sendable {
    public var columns: Int
    public var rows: Int
    public var gridSize: CGSize
    public var cellSize: CGSize
    public var iconSize: CGFloat
    public var topReserve: CGFloat
    public var bottomReserve: CGFloat

    public var pageSize: Int { columns * rows }

    public init(
        columns: Int,
        rows: Int,
        gridSize: CGSize,
        cellSize: CGSize,
        iconSize: CGFloat,
        topReserve: CGFloat,
        bottomReserve: CGFloat
    ) {
        self.columns = columns
        self.rows = rows
        self.gridSize = gridSize
        self.cellSize = cellSize
        self.iconSize = iconSize
        self.topReserve = topReserve
        self.bottomReserve = bottomReserve
    }

    /// Initial Launchpad grid. Shrinks the top and bottom reserves, then the column count,
    /// when the icon would fall below 48 pt. Callers must not persist the temporary page size.
    /// Screens larger than the 1440×900 reference grow the same proportions, so a built-in
    /// panel and an external display each get their own icon size.
    public static func compute(contentSize: CGSize, maxIcon: CGFloat = 128) -> GridMetrics {
        let ladders: [(Int, Int)] = [(7, 5), (6, 4), (5, 4), (4, 3)]
        let paddings: [(CGFloat, CGFloat)] = [(76, 60), (58, 44), (40, 28)]
        var last = make(contentSize: contentSize, columns: 4, rows: 3, top: 40, bottom: 28, maxIcon: maxIcon)
        for (columns, rows) in ladders {
            for (top, bottom) in paddings {
                let metrics = make(
                    contentSize: contentSize,
                    columns: columns,
                    rows: rows,
                    top: top,
                    bottom: bottom,
                    maxIcon: maxIcon
                )
                last = metrics
                if metrics.iconSize >= 48 {
                    return metrics
                }
            }
        }
        return last
    }

    private static func make(
        contentSize: CGSize,
        columns: Int,
        rows: Int,
        top: CGFloat,
        bottom: CGFloat,
        maxIcon: CGFloat
    ) -> GridMetrics {
        // Scale up from the 1440×900 reference only. Smaller screens keep the
        // reference caps and drop columns through the ladder instead.
        let scale = max(1, min(contentSize.width / 1440, contentSize.height / 900))
        let gridW = min(contentSize.width * 0.90, 1484 * scale)
        let gridH = min(max(0, contentSize.height - top - bottom), 950 * scale)
        let cellW = gridW / CGFloat(columns)
        let cellH = gridH / CGFloat(rows)
        let icon = max(0, min(maxIcon * scale, cellW * 0.72, cellH - 28))
        return GridMetrics(
            columns: columns,
            rows: rows,
            gridSize: CGSize(width: gridW, height: gridH),
            cellSize: CGSize(width: cellW, height: cellH),
            iconSize: icon,
            topReserve: top,
            bottomReserve: bottom
        )
    }
}

public enum Paging {
    public static func pageCount(itemCount: Int, pageSize: Int) -> Int {
        guard pageSize > 0 else { return 1 }
        if itemCount <= 0 { return 1 }
        return (itemCount + pageSize - 1) / pageSize
    }

    public static func showsDots(itemCount: Int, pageSize: Int) -> Bool {
        pageCount(itemCount: itemCount, pageSize: pageSize) > 1
    }

    public static func clamped(page: Int, itemCount: Int, pageSize: Int) -> Int {
        let pages = pageCount(itemCount: itemCount, pageSize: pageSize)
        return min(max(0, page), pages - 1)
    }

    /// Positive `deltaX` means the fingers moved right, which reveals the previous page.
    /// One gesture changes the page by at most one. The ends stay put.
    public static func turn(deltaX: CGFloat, threshold: CGFloat, page: Int, pageCount: Int) -> Int {
        guard pageCount > 0 else { return 0 }
        let direction: Int
        if deltaX >= threshold {
            direction = -1
        } else if deltaX <= -threshold {
            direction = 1
        } else {
            return min(max(0, page), pageCount - 1)
        }
        return min(max(0, page + direction), pageCount - 1)
    }
}

public enum FocusMove: Equatable, Sendable {
    case left, right, up, down
}

public enum GridFocus {
    /// Page-local movement. A nil focus becomes the first item. The last short row maps
    /// a downward move onto its nearest occupied column.
    public static func move(from index: Int?, itemCount: Int, columns: Int, direction: FocusMove) -> Int {
        guard itemCount > 0, columns > 0 else { return 0 }
        guard let index else { return 0 }
        let current = min(max(0, index), itemCount - 1)
        let column = current % columns
        let row = current / columns
        let rowCount = (itemCount + columns - 1) / columns
        switch direction {
        case .left:
            return max(0, current - 1)
        case .right:
            return min(itemCount - 1, current + 1)
        case .up:
            return row == 0 ? current : current - columns
        case .down:
            let next = current + columns
            if next < itemCount { return next }
            if row >= rowCount - 1 { return current }
            let lastRowStart = (rowCount - 1) * columns
            let lastRowCount = itemCount - lastRowStart
            let targetColumn = min(column, max(0, lastRowCount - 1))
            return lastRowStart + targetColumn
        }
    }
}
