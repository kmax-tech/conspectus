import Cocoa
import Quartz
import ConspectusCore

// The preview follows the editor's cursor LINE (ide mode). The middle nvim
// writes `@EDITOR_LINE:<line>:<source>[\t<pdf>]` to the FIFO; a TeX source
// is looked up in its PDF with `synctex view` (forward search) and the PDF
// jumps there, any other file scrolls the text preview that shows it. The
// counterpart of `@EDITOR_FILE:`, which decides WHICH file the preview shows.

/// How long `synctex view` may take. It reads one gzip file and answers in
/// milliseconds; the limit only keeps a file on a stalled network mount from
/// holding a thread for good.
private let synctexTimeout: TimeInterval = 5

/// Where the cursor line sits in the text preview after a jump: this share
/// of the visible height below the top, so the lines above it give context.
private let editorLineViewportShare: CGFloat = 0.25

extension Panel {
    /// FIFO handler (main thread): the editor reported its cursor line.
    /// 1. A TeX source (or any message naming a PDF) → the PDF becomes the
    ///    preview and jumps to the line. Skipped, with a warning, when the
    ///    PDF does not exist or the preview is pinned to another file.
    /// 2. Any other file → the text preview scrolls to the line if it shows
    ///    that file; otherwise the line is kept and applied when the file's
    ///    render lands (`showTextPreview`). It never replaces what the
    ///    preview shows — which file that is stays `@EDITOR_FILE:`'s call.
    /// Side effects: `editorLine`, `editorLineLookedUp`, `pdfOfSource`; may
    /// switch the preview to the PDF.
    func editorLineArrived(_ reported: EditorLine) {
        guard previewAttached else { return }   // no preview pane, nothing to move
        guard isTeXSource(reported.source) || reported.pdf != nil else {
            editorLine = reported
            showEditorLineInText(reported, indicate: true)
            return
        }
        let pdf = reported.pdf ?? siblingPDF(ofSource: reported.source)
        guard FileManager.default.fileExists(atPath: pdf) else {
            warn("conspectus: no PDF for \(reported.source):\(reported.line) — \(pdf) does not exist (build first)")
            NSSound.beep()
            return
        }
        if previewPinned, previewPath != pdf {
            warn("conspectus: the preview is pinned to \(previewPath ?? "another file") — "
                 + "not showing \(pdf) (⌘P unpins)")
            return
        }
        let cursor = EditorLine(line: reported.line, source: reported.source, pdf: pdf)
        editorLine = cursor
        editorLineLookedUp = false
        pdfOfSource[cursor.source] = pdf
        logEvent("editor line \(cursor.source):\(cursor.line) -> \(pdf)")
        update(pdf)   // the PDF branch of requestFilePreview shows the line
    }

    /// Ask `synctex view` where `cursor`'s line is in its PDF and bring the
    /// PDF view there, with the line marked (display-only, like a search
    /// hit). The answer is dropped when the editor has reported another line
    /// or the view shows another document by the time it arrives. No record
    /// (a source the PDF was not built from, no SyncTeX data) warns and
    /// leaves the view where it is. Side effects: sets `editorLineLookedUp`;
    /// spawns `synctex` off-thread; scrolls `pdfView` and sets its
    /// `highlightedSelections` on main.
    func showEditorLineInPDF(_ cursor: EditorLine) {
        guard let pdf = cursor.pdf else { return }
        editorLineLookedUp = true
        guard let synctex = synctexPath else {
            warn("conspectus: cannot show \(cursor.source):\(cursor.line) in the PDF — `synctex` was not found")
            return
        }
        let dir = (pdf as NSString).deletingLastPathComponent
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let answer: CommandResult
            do {
                answer = try runCommand([synctex, "view", "-i", "\(cursor.line):0:\(cursor.source)", "-o", pdf],
                                        in: dir, timeout: synctexTimeout)
            } catch {
                warn("conspectus: synctex view for \(cursor.source):\(cursor.line): \(error)")
                return
            }
            guard let hit = parseSyncTeXView(answer.stdout) else {
                warn("conspectus: synctex has no place for \(cursor.source):\(cursor.line) in \(pdf) — "
                     + "built without -synctex=1, or not from this source"
                     + (answer.stderr.isEmpty ? "" : " (\(answer.stderr))"))
                return
            }
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.editorLine == cursor,
                      let doc = self.pdfView.document, doc.documentURL?.path == pdf else { return }
                guard let page = doc.page(at: hit.page - 1) else {
                    warn("conspectus: synctex names page \(hit.page) of \(pdf), which has \(doc.pageCount)")
                    return
                }
                let box = hit.rect(pageHeight: Double(page.bounds(for: .mediaBox).height))
                // A little room below the baseline for descenders.
                let rect = NSRect(x: box.x, y: box.y - 3, width: box.width, height: box.height + 6)
                logEvent("editor line \(cursor.line) -> page \(hit.page) of \(pdf)")
                self.pdfView.go(to: rect, on: page)
                let mark = page.selection(for: rect)
                mark?.color = NSColor.systemYellow.withAlphaComponent(0.5)
                self.pdfView.highlightedSelections = mark.map { [$0] }
            }
        }
    }

    /// Scroll the text preview to `cursor`'s line, if it shows that file: a
    /// rendered markdown note to the block the line lies in (the renderer's
    /// anchors), a source listing to the line itself. `indicate` flashes the
    /// system's find indicator on the place — for a jump the user asked for,
    /// not for the silent return after a re-render. No-op while the text
    /// pane shows another file or its content has not landed (the render
    /// applies the kept line when it does). Side effects: scrolls
    /// `textScroll`; may show the find indicator.
    func showEditorLineInText(_ cursor: EditorLine, indicate: Bool) {
        guard cover == .text, let content = textContent, content.path == cursor.source,
              let storage = textView.textStorage, storage.length > 0,
              let lm = textView.layoutManager, let tc = textView.textContainer else { return }
        let offset: Int
        if let anchors = content.anchors {
            guard let anchored = anchorOffset(forLine: cursor.line, in: anchors) else { return }
            offset = anchored
        } else {
            offset = utf16OffsetOfLine(cursor.line, in: storage.string)
        }
        let start = min(offset, storage.length - 1)
        let lineRange = (storage.string as NSString).lineRange(for: NSRange(location: start, length: 0))
        lm.ensureLayout(for: tc)
        let glyphs = lm.glyphRange(forCharacterRange: NSRange(location: start, length: 1), actualCharacterRange: nil)
        let lineTop = lm.boundingRect(forGlyphRange: glyphs, in: tc).minY + textView.textContainerInset.height
        let visible = textScroll.contentView.bounds.height
        let maxY = max(0, textView.frame.height - visible)
        let y = min(maxY, max(0, lineTop - visible * editorLineViewportShare))
        textView.scroll(NSPoint(x: 0, y: y))
        logEvent("editor line \(cursor.line) -> offset \(offset) of \(cursor.source)")
        if indicate { textView.showFindIndicator(for: lineRange) }
    }
}
