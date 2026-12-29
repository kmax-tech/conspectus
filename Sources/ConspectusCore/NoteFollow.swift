import Foundation

// The PDF companion note and what the ide editor was sent: the state behind
// the note button, the editor auto-follow and the buffer sweep. The shell
// (Panel+Notes) asks nvim and draws the button; this value only remembers
// and decides.

/// A previewed PDF and the note that belongs to it.
public struct CompanionNote: Equatable, Sendable {
    public let pdf: String
    public let note: String

    public init(pdf: String, note: String) {
        self.pdf = pdf
        self.note = note
    }
}

/// The note state of the preview and the ide editor.
public struct NoteFollow: Equatable, Sendable {
    /// The previewed PDF's note; nil when the preview shows no PDF with one.
    /// Also the echo guard: nvim re-announcing this note must not take the
    /// preview off its PDF (`pdf(forEditorFile:)`).
    public private(set) var active: CompanionNote?
    /// Whether the active note's buffer is pinned. nvim's
    /// `b:conspectus_pinned` is the truth; this mirror only drives the button
    /// and is refreshed on every PDF hover.
    public var pinned = false
    /// The note the editor was last sent by the auto-follow — so re-hovering
    /// the same PDF sends nothing.
    public private(set) var lastPush: String?
    /// Every note the auto-follow ever sent: the sweep closes these (minus
    /// the current one; nvim spares pinned and modified buffers). All of them,
    /// not just the previous one: while a fresh nvim boots, deliveries race and
    /// can land out of order, which would leave an early note behind.
    public private(set) var autoBuffers: Set<String> = []

    public init() {}

    /// The note lookup for `pdf` answered: `note` (nil: none) and its pin.
    public mutating func resolved(pdf: String, note: String?, pinned: Bool) {
        active = note.map { CompanionNote(pdf: pdf, note: $0) }
        self.pinned = pinned
    }

    /// The preview now shows `path` (nil: no file — a folder, the ⌘L page).
    /// Drops the active note unless it belongs to `path`; returns whether it
    /// did, so the caller redraws the button.
    public mutating func previewMoved(to path: String?) -> Bool {
        guard let a = active, a.pdf != path else { return false }
        active = nil
        return true
    }

    /// The note the auto-follow should send now, recorded as sent; nil when
    /// there is none or it was the last one sent.
    public mutating func nextAutoPush() -> String? {
        guard let note = active?.note, note != lastPush else { return nil }
        lastPush = note
        autoBuffers.insert(note)
        return note
    }

    /// Whether `note` is still the auto-follow's latest — a delivery for an
    /// older one gives up.
    public func isLatestPush(_ note: String) -> Bool { lastPush == note }

    /// A fresh editor pane has none of the earlier pushes on screen: the next
    /// `nextAutoPush` sends the active note again.
    public mutating func editorOpened() { lastPush = nil }

    /// Auto-sent notes the sweep may close when `path` is delivered.
    public func staleAutoBuffers(delivering path: String) -> [String] {
        autoBuffers.subtracting([path]).sorted()
    }

    /// The PDF to preview for the editor's file `path`: the active note's
    /// PDF when `path` is that note, else nil.
    public func pdf(forEditorFile path: String) -> String? {
        active.flatMap { $0.note == path ? $0.pdf : nil }
    }
}
