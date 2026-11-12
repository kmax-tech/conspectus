import Cocoa
import SwiftTerm
import ConspectusCore

// Panel+ParentColumn — the mouse drags the edge of yazi's parent column (the
// left one, the enclosing folder).
//
// The column is drawn by yazi inside the terminal, so there is no AppKit
// divider to grab. Instead an invisible handle lies over the column's edge:
// the bundled plugin reports where the edge is (`@PARENT_COL:`, after every
// layout change), a drag sends the new width in cells back
// (`panesync-parent-width`), and yazi lays its columns out again. yazi stays
// the only thing that draws and knows the column; the app only moves its
// edge. The width moves in whole cells, holds for the session (it is sent
// again after a yazi restart), and a double-click returns to yazi's ratio.

/// The invisible strip over the parent column's edge. Reports drags and
/// double-clicks; draws nothing.
final class ParentColumnHandle: NSView {
    /// Mouse x during a drag, in the superview's (the pane's) coordinates.
    var onDrag: ((CGFloat) -> Void)?
    var onDoubleClick: (() -> Void)?

    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }

    // The terminal below sets its own cursor on mouse moves; a cursor-update
    // tracking area makes the resize arrow win over this strip.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.cursorUpdate, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }
    override func cursorUpdate(with event: NSEvent) { NSCursor.resizeLeftRight.set() }

    // A drag may start in an inactive window, like on a split divider.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { onDoubleClick?() }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let pane = superview else { return }
        onDrag?(pane.convert(event.locationInWindow, from: nil).x)
    }
}

extension Panel {
    /// The yazi terminal of a peer letter — the inverse of `peerLetter(of:)`.
    /// nil for "R" while there is no second yazi pane.
    func yaziTerm(forPeer peer: String) -> LocalProcessTerminalView? {
        peer == "R" ? term2 : term
    }

    /// FIFO handler (main thread): a yazi pane announced where its parent
    /// column sits (`@PARENT_COL:` body). Moves that pane's handle onto the
    /// edge. A pane that comes back without the width dragged this session —
    /// yazi restarted for a re-theme, the plugin's state is new — gets it sent
    /// again, unless the pane is too narrow to hold it. A malformed body
    /// keeps the previous report and warns.
    /// Side effects: `parentColumns`, the handle's frame, maybe `ya pub-to`.
    func parentColumnChanged(_ body: String) {
        guard let report = parseParentColumnReport(body) else {
            warn("conspectus: malformed @PARENT_COL FIFO message '\(body)' — keeping the previous column edge")
            return
        }
        parentColumns[report.peer] = report
        placeParentColumnHandle(report.peer)
        if let wanted = parentColumnWanted[report.peer], wanted != report.width, wanted < report.area {
            publishToYazi("panesync-parent-width", body: "\(report.peer) \(wanted)")
        }
    }

    /// Put both panes' handles where the last reports say the edges are —
    /// after anything that moves the cell grid without a new report in hand
    /// (text size, the rows above yazi's list).
    func placeParentColumnHandles() {
        for peer in ["L", "R"] { placeParentColumnHandle(peer) }
    }

    /// Lay the handle of one pane over its parent column's edge: two cells
    /// wide around the cell boundary (yazi draws the border line inside one
    /// of the two), from the first list row down to above the status row — the
    /// tab bar and the path above stay clickable. Created on first use and
    /// again for a new pane (a closed split takes its handle with it). Hidden
    /// until the pane has reported.
    /// Side effects: adds/frames the handle view in the pane.
    func placeParentColumnHandle(_ peer: String) {
        guard let report = parentColumns[peer], let t = yaziTerm(forPeer: peer),
              let pane = t.superview, report.width > 0 else {
            parentColumnHandles[peer]?.isHidden = true
            return
        }
        let handle: ParentColumnHandle
        if let existing = parentColumnHandles[peer], existing.superview === pane {
            handle = existing
        } else {
            parentColumnHandles[peer]?.removeFromSuperview()
            handle = ParentColumnHandle()
            handle.autoresizingMask = [.height]
            handle.onDrag = { [weak self] x in self?.dragParentColumn(peer, toPaneX: x) }
            handle.onDoubleClick = { [weak self] in self?.resetParentColumn(peer) }
            pane.addSubview(handle)   // above the terminal view
            parentColumnHandles[peer] = handle
        }
        let cellWidth = terminalCellWidth(scale: window.backingScaleFactor)
        let cellHeight = terminalCellHeight()
        let edge = t.frame.minX + CGFloat(report.edge) * cellWidth
        let top = t.frame.maxY - CGFloat(yaziListTop) * cellHeight
        let bottom = t.frame.minY + cellHeight
        handle.frame = NSRect(x: edge - cellWidth, y: bottom, width: 2 * cellWidth, height: max(0, top - bottom))
        handle.isHidden = false
    }

    /// A drag on a pane's handle reached pane-x `x`: ask that yazi for the
    /// parent-column width whose edge is nearest (`parentColumnWidth`, with
    /// its limits). Sent only when the width changes by a whole cell, so a
    /// drag costs one message per cell; the handle follows when yazi reports
    /// the new layout. `ya pub-to 0` reaches every yazi with that peer letter,
    /// so a second conspectus window follows too — as with every other
    /// message the app sends.
    /// Side effects: `parentColumnWanted`, spawns `ya pub-to`.
    func dragParentColumn(_ peer: String, toPaneX x: CGFloat) {
        guard let report = parentColumns[peer], let t = yaziTerm(forPeer: peer) else { return }
        let cells = parentColumnWidth(forDragTo: Double(x - t.frame.minX),
                                      cellWidth: Double(terminalCellWidth(scale: window.backingScaleFactor)),
                                      columnStart: report.x, area: report.area)
        guard cells != (parentColumnWanted[peer] ?? report.width) else { return }
        parentColumnWanted[peer] = cells
        publishToYazi("panesync-parent-width", body: "\(peer) \(cells)")
    }

    /// Double-click on a handle: give the column back to yazi's own ratio
    /// (width 0 in the message). Side effects: `parentColumnWanted`, spawns
    /// `ya pub-to`.
    func resetParentColumn(_ peer: String) {
        parentColumnWanted[peer] = nil
        publishToYazi("panesync-parent-width", body: "\(peer) 0")
    }
}
