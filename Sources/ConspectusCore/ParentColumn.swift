import Foundation

/// Where yazi's parent column (the left one, the enclosing folder) sits in a
/// pane, as the bundled plugin reports it over the FIFO after every layout
/// change (`@PARENT_COL:<peer>:<x>:<width>:<area>`, all in terminal cells).
/// The app puts its drag handle on the column's right edge.
public struct ParentColumnReport: Equatable, Sendable {
    /// Which pane: "L" or "R" (`CONSPECTUS_PEER`).
    public let peer: String
    /// First cell of the column (0 unless yazi's layout is indented).
    public let x: Int
    /// Width of the column in cells.
    public let width: Int
    /// Width of the whole column area (parent + current + preview) in cells.
    public let area: Int

    public init(peer: String, x: Int, width: Int, area: Int) {
        self.peer = peer; self.x = x; self.width = width; self.area = area
    }

    /// The cell boundary between the parent column and the file list.
    public var edge: Int { x + width }
}

/// Parse the body of a `@PARENT_COL:` message. nil when it is not
/// `<L|R>:<x>:<width>:<area>` with non-negative numbers and the column inside
/// the area — the caller warns and keeps the previous report.
public func parseParentColumnReport(_ body: String) -> ParentColumnReport? {
    let parts = body.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
    guard parts.count == 4, parts[0] == "L" || parts[0] == "R",
          let x = Int(parts[1]), let width = Int(parts[2]), let area = Int(parts[3]),
          x >= 0, width >= 0, area > 0, width <= area else { return nil }
    return ParentColumnReport(peer: parts[0], x: x, width: width, area: area)
}

/// Narrowest parent column a drag can set: icon, a few letters and the "…".
public let parentColumnMinWidth = 6
/// Cells a drag always leaves to the file list (name, size and date column).
public let parentColumnMinRest = 24

/// The parent-column width (cells) for a drag to `offset` points right of the
/// terminal's left edge: the nearest cell boundary, minus the column's start,
/// kept between `parentColumnMinWidth` and what leaves `parentColumnMinRest`
/// cells to the rest. Clamping is the point — a drag past the limit is the
/// normal end of the range. An area too narrow for both limits keeps the
/// minimum width.
public func parentColumnWidth(forDragTo offset: Double, cellWidth: Double,
                              columnStart: Int, area: Int) -> Int {
    precondition(cellWidth > 0, "cell width must be positive")
    let cells = Int((offset / cellWidth).rounded()) - columnStart
    let widest = max(parentColumnMinWidth, area - parentColumnMinRest)
    return min(max(cells, parentColumnMinWidth), widest)
}
