import Cocoa
import ConspectusCore
import SwiftTerm

// Window, menu, and pane construction; the two split-view layers and their
// layout. Pane layout is two independent toggles: the second yazi pane (⌘D)
// and the preview pane (⌘E, always rightmost); the bottom terminal (⌘J)
// hangs below both in the outer split.

/// Split view whose thin divider is drawn in the palette instead of the system
/// divider colour. The colour is read on every draw, so a theme change only
/// needs a redisplay (`styleWindowChrome`).
final class PaletteSplitView: NSSplitView {
    override var dividerColor: NSColor { chromeDividerColor() }
}

extension Panel {
    /// Build the right pane: Quick Look preview (files) stacked with a
    /// directory listing (folders); `update` toggles which one is visible.
    func buildRightPane() {
        rightContainer = NSView(frame: NSRect(x: 0, y: 0, width: 620, height: 900))
        preview = IntentFocusPreviewView(frame: rightContainer.bounds, style: .normal) ?? IntentFocusPreviewView()
        preview.autoresizingMask = [.width, .height]
        preview.onFocusLeft = { [weak self] in self?.focusLeftPane() }
        folderScroll = NSScrollView(frame: rightContainer.bounds)
        folderScroll.hasVerticalScroller = true
        folderScroll.autoresizingMask = [.width, .height]
        folderText = NonFocusableTextView(frame: rightContainer.bounds)
        folderText.isEditable = false
        folderText.isVerticallyResizable = true
        folderText.isHorizontallyResizable = false
        folderText.autoresizingMask = [.width]
        folderText.textContainerInset = NSSize(width: 10, height: 10)
        folderText.textContainer?.widthTracksTextView = true
        // Folder rows are clickable links (navigate yazi there); keep their
        // own colors — only the cursor signals clickability.
        folderText.linkTextAttributes = [.cursor: NSCursor.pointingHand]
        folderText.delegate = self
        folderScroll.documentView = folderText
        folderScroll.isHidden = true
        styleFolder()
        rightContainer.addSubview(preview)
        // The PDF pane (toolbar + PDFKit view) sits ABOVE the always-alive
        // Quick Look view (cover pattern) and BELOW the folder listing; it is
        // entirely our own, so hiding/showing it is safe — the QL hide/unhide
        // rules don't apply.
        buildPDFPane()
        rightContainer.addSubview(pdfPane)
        buildTextPreview()
        rightContainer.addSubview(textPane)
        buildImagePreview()
        rightContainer.addSubview(imageView)
        rightContainer.addSubview(folderScroll)
        buildVCSBar()
        rightContainer.addSubview(vcsBar)
        previewFocusRing = PassthroughBorderView(frame: rightContainer.bounds)
        previewFocusRing.autoresizingMask = [.width, .height]
        rightContainer.addSubview(previewFocusRing)   // last -> stays on top
    }

    /// Native text preview: a pane holding an optional markdown toolbar (a
    /// rendered↔source segmented toggle, shown only for markdown) plus an
    /// NSTextView in a scroll view. The pane covers the QL view like the folder
    /// listing. Ours, in-process — safe to hide/show.
    func buildTextPreview() {
        textPane = NSView(frame: rightContainer.bounds)
        textPane.autoresizingMask = [.width, .height]

        textBar = NSView(frame: NSRect(x: 0, y: textPane.bounds.height - chromeBarHeight,
                                       width: textPane.bounds.width, height: chromeBarHeight))
        textBar.autoresizingMask = [.width, .minYMargin]
        textBar.wantsLayer = true
        // rendered (eye) ↔ source (code) toggle — like the Claude viewer.
        mdSegment = NSSegmentedControl(labels: [], trackingMode: .selectOne, target: self,
                                       action: #selector(mdSegmentChanged))
        mdSegment.segmentCount = 2
        mdSegment.setImage(NSImage(systemSymbolName: "eye", accessibilityDescription: "Rendered"), forSegment: 0)
        mdSegment.setImage(NSImage(systemSymbolName: "chevron.left.forwardslash.chevron.right", accessibilityDescription: "Source"), forSegment: 1)
        mdSegment.setToolTip("Rendered", forSegment: 0)
        mdSegment.setToolTip("Source", forSegment: 1)
        mdSegment.selectedSegment = markdownRender ? 0 : 1
        mdSegment.controlSize = .small   // the regular size is as tall as the bar itself
        mdSegment.translatesAutoresizingMaskIntoConstraints = false
        textBar.addSubview(mdSegment)
        BarEdgeView.attach(to: textBar, edge: .bottom)
        NSLayoutConstraint.activate([
            mdSegment.trailingAnchor.constraint(equalTo: textBar.trailingAnchor, constant: -chromeBarInset),
            mdSegment.centerYAnchor.constraint(equalTo: textBar.centerYAnchor),
        ])

        textScroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: textPane.bounds.width,
                                                height: textPane.bounds.height - chromeBarHeight))
        textScroll.hasVerticalScroller = true
        textScroll.autoresizingMask = [.width, .height]
        textView = IntentFocusTextView(frame: textScroll.bounds)
        textView.isEditable = false
        textView.isSelectable = true      // markable + copyable (⌘C via the Edit menu)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainerInset = NSSize(width: 12, height: 12)
        textView.textContainer?.widthTracksTextView = true
        textView.onFocusLeft = { [weak self] in self?.focusLeftPane() }
        textView.onToggleMarkdown = { [weak self] in self?.toggleMarkdownMode() }
        textScroll.documentView = textView

        textPane.addSubview(textScroll)
        textPane.addSubview(textBar)
        textPane.isHidden = true
    }

    /// The segmented toggle changed — apply the chosen markdown mode.
    @objc func mdSegmentChanged() {
        setMarkdownRender(mdSegment.selectedSegment == 0)
    }

    /// Native image preview: an NSImageView covering the QL view, scaled to fit
    /// with the theme background as letterbox.
    func buildImagePreview() {
        imageView = IntentFocusImageView(frame: rightContainer.bounds)
        imageView.autoresizingMask = [.width, .height]
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.imageAlignment = .alignCenter
        imageView.wantsLayer = true
        imageView.onFocusLeft = { [weak self] in self?.focusLeftPane() }
        imageView.isHidden = true
    }

    /// Wrap a terminal in a padded container: `termPadding` between the pane
    /// edge and the text, padding painted in the theme background. The split
    /// views hold these containers; the terminal autoresizes inside.
    func makeTermPane(_ t: LocalProcessTerminalView) -> NSView {
        let pane = NSView(frame: t.frame)
        pane.wantsLayer = true
        pane.layer?.backgroundColor = nsColor(activePalette().bg).cgColor
        t.frame = pane.bounds.insetBy(dx: termPadding, dy: termPadding)
        t.autoresizingMask = [.width, .height]
        pane.addSubview(t)
        return pane
    }

    /// Repaint the pane padding in the active palette (theme changes).
    func styleTermPanes() {
        let bg = nsColor(activePalette().bg).cgColor
        for pane in [termPane, term2Pane, editorPane, bottomPane] {
            pane?.layer?.backgroundColor = bg
        }
    }

    /// Build the split view holding terminal (left) and preview (right).
    func buildSplitView() {
        split = PaletteSplitView(frame: NSRect(x: 0, y: 0, width: 1340, height: 900))
        split.isVertical = true            // vertical divider -> panes side by side
        split.dividerStyle = .thin
        split.delegate = self              // keep proportions on resize, min widths
        termPane = makeTermPane(term)
        split.addSubview(termPane)
        split.addSubview(rightContainer)
        // Divider from the configured terminal share of the current width; the
        // delegate scales this ratio when the window (or restored frame) resizes.
        split.setPosition((split.frame.width * terminalSplitFraction).rounded(), ofDividerAt: 0)
    }

    /// Build the outer vertical stack: the pane split on top, optionally the
    /// bottom terminal (⌘J) below it.
    func buildOuterSplit() {
        outerSplit = PaletteSplitView(frame: NSRect(x: 0, y: 0, width: 1340, height: 900))
        outerSplit.isVertical = false      // horizontal divider -> stacked panes
        outerSplit.dividerStyle = .thin
        outerSplit.delegate = self
        outerSplit.addSubview(split)
    }

    /// Lay the outer stack out explicitly: the pane area fills the space, the
    /// bottom terminal (if open) gets `terminalHeight` (or keeps its current
    /// height), clamped to the minimums. NSSplitView's setPosition/delegate
    /// layout proved unreliable for programmatic add/remove (the added view
    /// ended up 0pt high), so the frames are set directly.
    func layoutOuterPanes(terminalHeight: CGFloat? = nil) {
        let w = outerSplit.frame.width
        let h = outerSplit.frame.height
        guard let pane = bottomPane, pane.superview === outerSplit else {
            split.frame = NSRect(x: 0, y: 0, width: w, height: h)
            return
        }
        let want = terminalHeight ?? pane.frame.height
        let termH = min(max(minTermHeight, want),
                        max(minTermHeight, h - minPane - outerSplit.dividerThickness))
        let mainH = h - termH - outerSplit.dividerThickness
        split.frame = NSRect(x: 0, y: 0, width: w, height: mainH)
        pane.frame = NSRect(x: 0, y: mainH + outerSplit.dividerThickness, width: w, height: termH)
    }

    /// Build the shortcut bar, laid out like a status line: the state that
    /// changes (`hintStateText`) on the left, the fixed key/label pairs
    /// (`hintText`) on the right. The state keeps its full width; the
    /// shortcuts get what is left and truncate at the tail on narrow windows.
    func buildHintBar() {
        hintBar = NSView(frame: NSRect(x: 0, y: 0, width: 1340, height: chromeBarHeight))
        hintBar.autoresizingMask = [.width]
        hintStateText = makeHintLabel(alignment: .left)
        hintText = makeHintLabel(alignment: .right)
        // The state wins the width: it neither stretches nor gets squeezed
        // while the shortcuts can still give way.
        hintStateText.setContentHuggingPriority(.required, for: .horizontal)
        hintStateText.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        hintText.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        NSLayoutConstraint.activate([
            hintStateText.leadingAnchor.constraint(equalTo: hintBar.leadingAnchor, constant: chromeBarInset),
            hintStateText.centerYAnchor.constraint(equalTo: hintBar.centerYAnchor),
            hintText.leadingAnchor.constraint(greaterThanOrEqualTo: hintStateText.trailingAnchor,
                                              constant: hintStateGap),
            hintText.trailingAnchor.constraint(equalTo: hintBar.trailingAnchor, constant: -chromeBarInset),
            hintText.centerYAnchor.constraint(equalTo: hintBar.centerYAnchor),
        ])
        BarEdgeView.attach(to: hintBar, edge: .top)
        styleHintBar()
    }

    /// One single-line label of the shortcut bar, added to it and positioned
    /// by constraints.
    private func makeHintLabel(alignment: NSTextAlignment) -> NSTextField {
        let label = NSTextField(labelWithString: "")
        label.lineBreakMode = .byTruncatingTail
        label.alignment = alignment
        label.translatesAutoresizingMaskIntoConstraints = false
        hintBar.addSubview(label)
        return label
    }

    /// (Re-)render the shortcut bar in the active palette; called on build,
    /// whenever the state on the left changes, and on appearance changes.
    func styleHintBar() {
        guard let hintBar = hintBar, let hintText = hintText, let hintStateText = hintStateText else { return }
        hintBar.wantsLayer = true
        hintBar.layer?.backgroundColor = nsColor(activePalette().bg).cgColor
        hintStateText.attributedStringValue = hintStateLine()
        hintText.attributedStringValue = hintShortcutLine()
    }

    /// Left side of the shortcut bar — the one slot that changes: a pending
    /// yazi re-theme first (it waits on something the user can finish or
    /// clear), then the yank buffer while one exists, the tip of the day
    /// otherwise. The yank line mirrors yazi's badge colors (green = copied,
    /// red = cut) and says WHAT is in the buffer, which yazi itself no longer
    /// shows once you navigate away. Empty when none of them applies.
    private func hintStateLine() -> NSAttributedString {
        let pal = activePalette()
        let font = chromeBarFont()
        let keyColor = nsColor(pal.ansi[3])                          // yellow accent
        let labelColor = nsColor(pal.fg).withAlphaComponent(0.8)
        let s = NSMutableAttributedString()
        if let note = yaziRethemeNote {
            s.append(NSAttributedString(string: "🎨 " + note,
                                        attributes: [.font: font, .foregroundColor: keyColor]))
        } else if !yaziRethemePending.isEmpty {
            let waiting = rethemeWaitSummary(pending: yaziRethemePending, refusals: yaziRethemeRefusals)
            s.append(NSAttributedString(string: "🎨 " + waiting,
                                        attributes: [.font: font, .foregroundColor: keyColor]))
        } else if let yank = yankState, let summary = yankHintSummary(yank) {
            let modeColor = nsColor(pal.ansi[yank.isCut ? 1 : 2])
            s.append(NSAttributedString(string: "⧉ " + summary,
                                        attributes: [.font: font, .foregroundColor: modeColor]))
            s.append(NSAttributedString(string: " — p paste · Y cancel",
                                        attributes: [.font: font, .foregroundColor: labelColor]))
        } else if let tip = tipOfTheDay(on: Date()) {
            s.append(NSAttributedString(string: "💡 " + tip.keys + " ",
                                        attributes: [.font: font, .foregroundColor: keyColor]))
            s.append(NSAttributedString(string: tip.short,
                                        attributes: [.font: font, .foregroundColor: labelColor]))
        }
        return s
    }

    /// Right side of the shortcut bar — the fixed key/label pairs, in the
    /// same colors as the tip on the left (dimming them cost legibility).
    private func hintShortcutLine() -> NSAttributedString {
        let pal = activePalette()
        let font = chromeBarFont()
        let keyColor = nsColor(pal.ansi[3])                          // yellow accent
        let labelColor = nsColor(pal.fg).withAlphaComponent(0.8)
        let s = NSMutableAttributedString()
        for (i, hint) in shortcutHints.enumerated() {
            if i > 0 { s.append(NSAttributedString(string: "   ", attributes: [.font: font])) }
            s.append(NSAttributedString(string: hint.key + " ",
                                        attributes: [.font: font, .foregroundColor: keyColor]))
            s.append(NSAttributedString(string: hint.label,
                                        attributes: [.font: font, .foregroundColor: labelColor]))
        }
        return s
    }

    /// FIFO handler: yazi's yank buffer changed (`@YANK:` message body).
    /// Side effects: updates the stored yank state, re-renders the shortcut
    /// bar. A malformed body is warned about and ignored — never guessed at.
    func yankChanged(_ body: String) {
        guard let state = parseYankMessage(body) else {
            warn("conspectus: malformed @YANK FIFO message '\(body)' — ignored")
            return
        }
        yankState = state.paths.isEmpty ? nil : state
        styleHintBar()
        pasteboardFollowsMenuCopy(state)
    }

    /// Show/hide the shortcut bar per the persisted preference and lay the
    /// split view out above it.
    func applyHintBarVisibility() {
        guard let content = window?.contentView else { return }
        let visible = UserDefaults.standard.bool(forKey: showHintsKey)
        hintBar.isHidden = !visible
        let barH = visible ? chromeBarHeight : 0
        hintBar.frame = NSRect(x: 0, y: 0, width: content.bounds.width, height: chromeBarHeight)
        outerSplit.frame = NSRect(x: 0, y: barH, width: content.bounds.width,
                                  height: content.bounds.height - barH)
        layoutOuterPanes()
    }

    /// Toggle the shortcut bar. Side effects: persists the choice in
    /// UserDefaults so it survives relaunches.
    @objc func toggleHintBar() {
        let d = UserDefaults.standard
        d.set(!d.bool(forKey: showHintsKey), forKey: showHintsKey)
        applyHintBarVisibility()
    }

    /// Build the main window: split view above the shortcut bar; remembers
    /// size/position across launches (including the split layout width).
    func buildWindow() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1340, height: 900),
                          styleMask: [.titled, .closable, .resizable, .miniaturizable],
                          backing: .buffered, defer: false)
        window.title = "conspectus"
        // AppKit's legacy default releases a closed window even though `self.window`
        // still points at it — the next access (e.g. applicationDidResignActive
        // touching firstResponder) is then a use-after-free crash. Keep ownership
        // with ARC; closing quits the app via
        // applicationShouldTerminateAfterLastWindowClosed.
        window.isReleasedWhenClosed = false
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 1340, height: 900))
        outerSplit.autoresizingMask = [.width, .height]
        content.addSubview(hintBar)
        content.addSubview(outerSplit)
        window.contentView = content
        styleWindowChrome()
        applyHintBarVisibility()
        if !window.setFrameUsingName("ConspectusMain") { window.center() }
        window.setFrameAutosaveName("ConspectusMain")
        focusObservation = window.observe(\.firstResponder) { [weak self] _, _ in
            self?.focusDidChange()
        }
    }

    /// Paint the window chrome in the active palette: the titlebar is
    /// transparent and shows the window background, so titlebar, panes and
    /// bars read as one surface; the dividers redraw in the palette hairline.
    /// Called on build and on every appearance change.
    func styleWindowChrome() {
        window.titlebarAppearsTransparent = true
        window.backgroundColor = nsColor(activePalette().bg)
        split.needsDisplay = true
        outerSplit.needsDisplay = true
        styleTitlebarButtons()
    }

    /// Titlebar toggles for the two panes (second yazi, Quick Look preview) —
    /// clicks never fight yazi for the keyboard. Borderless icons; whether
    /// one is "on" is read from the actual layout (`styleTitlebarButtons`).
    func addTitlebarButtons() {
        splitButton = makeTitlebarButton(symbol: "rectangle.split.2x1", tip: "Split pane (⌘D)",
                                         action: #selector(toggleSecondPane))
        previewButton = makeTitlebarButton(symbol: "sidebar.right", tip: "Preview pane (⌘E)",
                                           action: #selector(togglePreviewPane))
        let stack = NSStackView(views: [splitButton, previewButton])
        stack.orientation = .horizontal
        stack.spacing = 4
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 10)
        let acc = NSTitlebarAccessoryViewController()
        acc.layoutAttribute = .right
        acc.view = stack
        window.addTitlebarAccessoryViewController(acc)
        styleTitlebarButtons()
    }

    /// One borderless icon button for the titlebar; the tooltip names the
    /// action and its key, since the icon carries no label.
    func makeTitlebarButton(symbol: String, tip: String, action: Selector) -> NSButton {
        guard let img = NSImage(systemSymbolName: symbol, accessibilityDescription: tip) else {
            die("conspectus: SF Symbol '\(symbol)' missing — titlebar button cannot be drawn")
        }
        let btn = NSButton(image: img, target: self, action: action)
        btn.setButtonType(.momentaryPushIn)
        btn.isBordered = false
        btn.toolTip = tip
        btn.widthAnchor.constraint(equalToConstant: 26).isActive = true
        btn.heightAnchor.constraint(equalToConstant: 22).isActive = true
        return btn
    }

    /// Tint the titlebar toggles from the layout they mirror: accent while the
    /// pane is shown, dimmed text colour while it is not. No-op before the
    /// buttons exist (the window chrome is styled first).
    func styleTitlebarButtons() {
        guard let splitButton = splitButton, let previewButton = previewButton else { return }
        let off = nsColor(activePalette().fg).withAlphaComponent(0.55)
        splitButton.contentTintColor = term2 != nil ? chromeAccentColor() : off
        previewButton.contentTintColor = previewAttached ? chromeAccentColor() : off
    }

    // Minimal main menu so the app is keyboard-centric: menu key equivalents are
    // handled before the terminal view sees the keys (SwiftTerm has no
    // performKeyEquivalent), so nothing is intercepted inside yazi itself.
    // The keys are the `keyEquivalent`s set below; the list the user reads is
    // the cheat sheet (`cheatSheetGroups`, group "conspectus") — a second list
    // here went stale at 9 of 37.
    func buildMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem(); main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: "Hide Conspectus", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"))
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(NSMenuItem(title: "Quit Conspectus", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appItem.submenu = appMenu

        // File menu: the context menu's file operations (Finder keeps them
        // here too), then printing, where macOS keeps it. ⌥⌘P (not the
        // standard ⌘P): ⌘P pins the preview and ⇧⌘P is the per-folder
        // preview switch — both older, both in muscle memory.
        let fileItem = NSMenuItem(); main.addItem(fileItem)
        let fileMenu = NSMenu(title: "File")
        addFileOperationItems(fileMenu)
        fileMenu.addItem(NSMenuItem.separator())
        let printItem = NSMenuItem(title: "Print Previewed File…", action: #selector(printPreviewFile),
                                   keyEquivalent: "p")
        printItem.keyEquivalentModifierMask = [.command, .option]
        printItem.target = self
        fileMenu.addItem(printItem)
        fileItem.submenu = fileMenu

        // Edit menu: standard first-responder actions (target nil), so ⌘C
        // copies the selected text in whatever preview is focused — the PDFView
        // and the text/markdown NSTextView both implement copy:/selectAll:, and
        // ⌘A selects all. Without this menu ⌘C never reaches the first responder
        // (a key equivalent needs a menu item), so selection couldn't be copied.
        // Cut/Paste are included for completeness — AppKit auto-disables them on
        // the read-only previews and enables ⌘V paste in the terminal panes.
        // Copy is the one exception to target-nil: in a yazi pane without a
        // text selection it copies the FILE, Finder-style (copySmart); it
        // forwards to the first responder everywhere else.
        let editItem = NSMenuItem(); main.addItem(editItem)
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(NSMenuItem(title: "Cut",   action: #selector(NSText.cut(_:)),   keyEquivalent: "x"))
        let copy = NSMenuItem(title: "Copy", action: #selector(copySmart(_:)), keyEquivalent: "c")
        copy.target = self
        editMenu.addItem(copy)
        editMenu.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editItem.submenu = editMenu

        let viewItem = NSMenuItem(); main.addItem(viewItem)
        let viewMenu = NSMenu(title: "View")
        let toggle = NSMenuItem(title: "Toggle Split Pane", action: #selector(toggleSecondPane), keyEquivalent: "d")
        toggle.target = self
        viewMenu.addItem(toggle)
        let previewToggle = NSMenuItem(title: "Toggle Preview Pane", action: #selector(togglePreviewPane), keyEquivalent: "e")
        previewToggle.target = self
        viewMenu.addItem(previewToggle)
        let pinToggle = NSMenuItem(title: "Pin Preview to File", action: #selector(togglePreviewPin), keyEquivalent: "p")
        pinToggle.target = self
        viewMenu.addItem(pinToggle)
        pinMenuItem = pinToggle
        // ⇧⌘P: session toggle for the per-folder preview off-switch — previews
        // off for the folder being browsed and its subtree (slow network
        // mount), or back on where CONSPECTUS_PREVIEW_SKIP_DIRS turned them off.
        let skipToggle = NSMenuItem(title: "Toggle Preview in This Folder",
                                    action: #selector(togglePreviewSkipHere), keyEquivalent: "P")
        skipToggle.target = self
        viewMenu.addItem(skipToggle)
        // ⌘N: the PDF's companion note into the editor — and a deliberate open
        // pins its buffer (the auto-follow GC keeps hands off). Works from any
        // pane, so collecting notes never needs the PDF pane focused.
        let noteOpen = NSMenuItem(title: "Open PDF Note in Editor (pin)", action: #selector(openPDFNote), keyEquivalent: "n")
        noteOpen.target = self
        viewMenu.addItem(noteOpen)
        // ⌘L: yazi's selection as a clickable list in the preview — the only
        // cross-directory view of it (yazi highlights marks only inside their
        // source directory; the yellow badge just counts).
        let selectedList = NSMenuItem(title: "Show Yazi Selection in Preview",
                                      action: #selector(requestSelectedList), keyEquivalent: "l")
        selectedList.target = self
        viewMenu.addItem(selectedList)
        // ⇧⌘L: the same list for yazi's yank buffer (what y / x / the context
        // menu's Copy / Cut hold) — the bar only names the first file.
        let yankList = NSMenuItem(title: "Show Yazi Clipboard in Preview",
                                  action: #selector(showYankList(_:)), keyEquivalent: "L")
        yankList.target = self
        viewMenu.addItem(yankList)
        let ideToggle = NSMenuItem(title: "Toggle Editor Pane (nvim)", action: #selector(toggleEditorPane), keyEquivalent: "i")
        ideToggle.target = self
        viewMenu.addItem(ideToggle)
        let termToggle = NSMenuItem(title: "Toggle Terminal Panel", action: #selector(toggleBottomTerminal), keyEquivalent: "j")
        termToggle.target = self
        viewMenu.addItem(termToggle)
        // ⌘R: restart the yazi pane(s) in place — re-theme after a light↔dark
        // switch (yazi picks its flavor only at startup). The plugin refuses
        // while file tasks run, so nothing is ever aborted.
        let reload = NSMenuItem(title: "Reload File Panes (re-theme yazi)", action: #selector(reloadYaziPanes), keyEquivalent: "r")
        reload.target = self
        viewMenu.addItem(reload)
        // ⌘W = "close tab" muscle memory: closes the terminal panel when it is
        // open and deliberately does nothing otherwise — it must never take
        // the whole window down.
        let closeTerm = NSMenuItem(title: "Close Terminal Panel", action: #selector(closeTerminalPanel), keyEquivalent: "w")
        closeTerm.target = self
        viewMenu.addItem(closeTerm)
        let hints = NSMenuItem(title: "Toggle Shortcut Bar", action: #selector(toggleHintBar), keyEquivalent: "/")
        hints.target = self
        viewMenu.addItem(hints)
        let cheat = NSMenuItem(title: "Keyboard Cheat Sheet", action: #selector(toggleCheatSheet), keyEquivalent: "k")
        cheat.target = self
        viewMenu.addItem(cheat)
        addTextSizeItems(viewMenu)
        // Pane focus follows the kitty/WezTerm/smart-splits convention from
        // the dotfiles (keybindings.md): plain ⌥-arrows move focus between
        // panes; ⌥⌘ stays as a silent alias for the old chord. Trade-off,
        // same as in kitty: ⌥←/→ no longer reach the shell as word jumps —
        // M-b/M-f and C-a/C-e still do.
        addFocusItem(viewMenu, "Focus Left Pane", NSLeftArrowFunctionKey, #selector(focusLeftPane))
        addFocusItem(viewMenu, "Focus Right Pane", NSRightArrowFunctionKey, #selector(focusRightPane))
        addFocusItem(viewMenu, "Focus Terminal Panel", NSDownArrowFunctionKey, #selector(focusDown))
        addFocusItem(viewMenu, "Focus Pane Above", NSUpArrowFunctionKey, #selector(focusUp))
        // HHKB-friendly alternates for horizontal focus: ⌥[ / ⌥] — no arrow
        // keys needed. Same actions as ⌥←/→; both stay live.
        addFocusKeyItem(viewMenu, "Focus Left Pane (⌥[)", "[", #selector(focusLeftPane))
        addFocusKeyItem(viewMenu, "Focus Right Pane (⌥])", "]", #selector(focusRightPane))
        // WezTerm-style keyboard resize: ⌃⌘→ widens the focused pane, ⌃⌘←
        // narrows it (neighbours absorb; the delegate clamps to minPane). ⌃⌘
        // (not ⌥, which is focus) keeps the two gestures distinct.
        addResizeItem(viewMenu, "Grow Focused Pane", NSRightArrowFunctionKey, #selector(growFocusedPane))
        addResizeItem(viewMenu, "Shrink Focused Pane", NSLeftArrowFunctionKey, #selector(shrinkFocusedPane))
        viewItem.submenu = viewMenu

        // Go menu: browser/Finder semantics for the file panes. ⌘[ / ⌘] are
        // the keyboard twins of the mouse's side buttons — and the fallback
        // for mice whose driver already maps those buttons to ⌘[ / ⌘] instead
        // of delivering them as buttons 3/4.
        let goItem = NSMenuItem(); main.addItem(goItem)
        let goMenu = NSMenu(title: "Go")
        let back = NSMenuItem(title: "Back", action: #selector(historyBack), keyEquivalent: "[")
        back.target = self
        goMenu.addItem(back)
        let forward = NSMenuItem(title: "Forward", action: #selector(historyForward), keyEquivalent: "]")
        forward.target = self
        goMenu.addItem(forward)
        goMenu.addItem(NSMenuItem.separator())
        // ⌘↑ is Finder's "Enclosing Folder"; the columns can only descend, so
        // this (and the header path bar) is how you leave a directory.
        let up = NSMenuItem(title: "Enclosing Folder", action: #selector(goUp),
                            keyEquivalent: String(UnicodeScalar(NSUpArrowFunctionKey)!))
        up.keyEquivalentModifierMask = [.command]
        up.target = self
        goMenu.addItem(up)
        goMenu.addItem(NSMenuItem.separator())
        // ⌥⌘R is VS Code's key for the same command, and the GUI half of the
        // cross-tool "reveal" contract (the keyboard half is yazi's `E f`).
        // It sits one modifier away from ⌘R (reload panes) on purpose: the
        // parity with the other apps outweighs the neighbourhood.
        let reveal = NSMenuItem(title: "Reveal in Finder", action: #selector(revealInFinder),
                                keyEquivalent: "r")
        reveal.keyEquivalentModifierMask = [.command, .option]
        reveal.target = self
        goMenu.addItem(reveal)
        // ⌥⌘U — update the folder yazi is in after a look at what changes:
        // lazycvs' update preview in a CVS checkout, git fetch + log in a
        // git repository; a menu key, so it works from every pane (no yazi
        // keymap needed).
        let vcsUpdate = NSMenuItem(title: "VCS Update… (CVS / git)", action: #selector(vcsUpdateHere),
                                   keyEquivalent: "u")
        vcsUpdate.keyEquivalentModifierMask = [.command, .option]
        vcsUpdate.target = self
        goMenu.addItem(vcsUpdate)
        // ⇧⌥⌘U — the stronger form on Shift (as lazycvs' u / U): lazycvs'
        // force update for yazi's folder, server version wins after one y.
        let forceUpdate = NSMenuItem(title: "CVS Force Update (server wins)", action: #selector(cvsForceUpdateHere),
                                     keyEquivalent: "U")
        forceUpdate.keyEquivalentModifierMask = [.command, .option]
        forceUpdate.target = self
        goMenu.addItem(forceUpdate)
        // Network Mounts is a submenu built when it opens (Panel+Mounts,
        // `menuNeedsUpdate`): Show in Preview (⇧⌘K, Finder's Go ▸ Network),
        // then Mount / Unmount per mount. A fixed first item keeps the key
        // registered while the menu is closed.
        let mounts = NSMenuItem(title: mountMenuTitle, action: nil, keyEquivalent: "")
        let mountMenu = NSMenu(title: mountMenuTitle)
        mountMenu.delegate = self
        let showMounts = NSMenuItem(title: "Show in Preview", action: #selector(showMountList), keyEquivalent: "K")
        showMounts.target = self
        mountMenu.addItem(showMounts)
        mounts.submenu = mountMenu
        goMenu.addItem(mounts)
        goMenu.addItem(NSMenuItem.separator())
        addTabItems(goMenu)
        goItem.submenu = goMenu

        // Help menu: registered as NSApp.helpMenu, so macOS adds its search
        // field — typing finds every menu item above, file operations
        // included. The cheat sheet sits here as well (⌘K is in View).
        let helpItem = NSMenuItem(); main.addItem(helpItem)
        let helpMenu = NSMenu(title: "Help")
        let helpCheat = NSMenuItem(title: "Keyboard Cheat Sheet", action: #selector(toggleCheatSheet), keyEquivalent: "")
        helpCheat.target = self
        helpMenu.addItem(helpCheat)
        helpItem.submenu = helpMenu
        NSApp.helpMenu = helpMenu

        NSApp.mainMenu = main
    }

    /// Add a focus menu item bound to ⌥+arrow, plus a ⌥⌘ alternate (shown
    /// only while ⌘ is held) so the old chord keeps working.
    func addFocusItem(_ menu: NSMenu, _ title: String, _ arrow: Int, _ action: Selector) {
        let key = String(UnicodeScalar(arrow)!)
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = [.option]; item.target = self
        menu.addItem(item)
        let alias = NSMenuItem(title: title, action: action, keyEquivalent: key)
        alias.keyEquivalentModifierMask = [.command, .option]; alias.target = self
        alias.isAlternate = true
        menu.addItem(alias)
    }

    /// Add the text-size items: ⌘+ larger, ⌘− smaller, ⌘0 back to the
    /// configured size — the browser/terminal chords. ⌘= is a hidden twin of
    /// ⌘+: on a US layout `+` sits on ⇧=, and nobody holds Shift to zoom.
    func addTextSizeItems(_ menu: NSMenu) {
        menu.addItem(NSMenuItem.separator())
        let larger = NSMenuItem(title: "Bigger Text", action: #selector(textLarger), keyEquivalent: "+")
        larger.target = self
        menu.addItem(larger)
        let largerUS = NSMenuItem(title: "Bigger Text", action: #selector(textLarger), keyEquivalent: "=")
        largerUS.target = self
        largerUS.isHidden = true
        largerUS.allowsKeyEquivalentWhenHidden = true
        menu.addItem(largerUS)
        let smaller = NSMenuItem(title: "Smaller Text", action: #selector(textSmaller), keyEquivalent: "-")
        smaller.target = self
        menu.addItem(smaller)
        let standard = NSMenuItem(title: "Actual Text Size", action: #selector(textStandardSize), keyEquivalent: "0")
        standard.target = self
        menu.addItem(standard)
        menu.addItem(NSMenuItem.separator())
    }

    @objc func textLarger()       { setTextScale(textScale.larger) }
    @objc func textSmaller()      { setTextScale(textScale.smaller) }
    @objc func textStandardSize() { setTextScale(.standard) }

    /// Set the session's text size and bring every pane to it: the terminals
    /// get the new font (SwiftTerm recomputes columns and rows and tells the
    /// program inside, so yazi and nvim redraw), the preview re-renders the
    /// hovered file or folder. A PDF on screen is left alone — it has its own
    /// zoom (`+` / `-` in the focused preview), and reloading it would only
    /// flicker. A selection or mount list on screen gives way to the hovered
    /// item, as after any hover. Not kept across launches: the start size is
    /// `CONSPECTUS_FONT_SIZE` / `CONSPECTUS_MD_FONT_SIZE`. Main thread only.
    /// Side effects: `textScale`, terminal fonts and grid sizes, preview.
    func setTextScale(_ scale: TextScale) {
        guard scale != textScale else { return }   // at a limit, or ⌘0 at 100 %
        textScale = scale
        logEvent("text scale -> \(scale.percent) %")
        for t in [term, term2, editorTerm, bottomTerm] { t?.font = terminalFont() }
        placeParentColumnHandles()   // same cells, new cell width
        if pdfPane.isHidden { refreshCurrentPreview() }
    }

    /// Add a focus menu item bound to ⌥+<char> (for the ⌥[ / ⌥] alternates).
    func addFocusKeyItem(_ menu: NSMenu, _ title: String, _ key: String, _ action: Selector) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = [.option]; item.target = self
        menu.addItem(item)
    }

    /// Add the yazi-tab items: ⇧⌘[ / ⇧⌘] cycle, ⌘1…⌘9 jump. Same keys as
    /// kitty and WezTerm use for their tabs (dotfiles `keybindings.md`), so
    /// the chord means "sibling tab" in every window on the screen. The nine
    /// numbered rows live in a submenu — their shortcuts work from anywhere,
    /// but listing them flat would bury the rest of the Go menu.
    ///
    /// Creating and closing tabs stays with yazi (`t`, `close`): those act on
    /// the pane you are in, and ⌘W must remain the safe "close terminal panel".
    func addTabItems(_ menu: NSMenu) {
        let prev = NSMenuItem(title: "Previous Tab", action: #selector(tabPrevious), keyEquivalent: "[")
        prev.keyEquivalentModifierMask = [.command, .shift]; prev.target = self
        menu.addItem(prev)
        let next = NSMenuItem(title: "Next Tab", action: #selector(tabNext), keyEquivalent: "]")
        next.keyEquivalentModifierMask = [.command, .shift]; next.target = self
        menu.addItem(next)
        let numbered = NSMenuItem(title: "Tab", action: nil, keyEquivalent: "")
        let numberedMenu = NSMenu(title: "Tab")
        for n in 1...9 {
            let item = NSMenuItem(title: "Tab \(n)", action: #selector(tabByNumber(_:)),
                                  keyEquivalent: String(n))
            item.keyEquivalentModifierMask = [.command]
            item.tag = n
            item.target = self
            numberedMenu.addItem(item)
        }
        numbered.submenu = numberedMenu
        menu.addItem(numbered)
    }

    /// Add a pane-resize menu item bound to ⌃⌘+arrow.
    func addResizeItem(_ menu: NSMenu, _ title: String, _ arrow: Int, _ action: Selector) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: String(UnicodeScalar(arrow)!))
        item.keyEquivalentModifierMask = [.command, .control]; item.target = self
        menu.addItem(item)
    }

    @objc func toggleSecondPane()  { term2 == nil ? addSecondPane() : removeSecondPane() }
    @objc func togglePreviewPane() { rightContainer.superview == nil ? attachPreview() : detachPreview() }

    func addSecondPane() {
        guard term2 == nil else { return }
        let t2 = makeTerm()
        term2 = t2
        let pane = makeTermPane(t2)
        term2Pane = pane
        // Keep the preview rightmost: the second terminal goes between the
        // left terminal and the preview container.
        if previewAttached {
            split.addSubview(pane, positioned: .above, relativeTo: termPane)
        } else {
            split.addSubview(pane)
        }
        redistributePanes()
        // Same FIFO as the left pane: only the pane being navigated emits
        // hover events, so the preview follows the active instance for free.
        launch(t2, extraEnv: ["QLPEEK_FIFO": fifoPath, "CONSPECTUS_PEER": "R",
                              "CONSPECTUS_NVIM": nvimSocketPath,
                              "CONSPECTUS_TABS_FILE": tabsFileR,
                              "CONSPECTUS_TABS_RESTORE": tabsRestoreDefault ? "1" : "0"])
        window.makeFirstResponder(t2)
        updateTitle()
    }

    /// Build the middle editor pane (ide mode): nvim running as an RPC server,
    /// between yazi (left) and the preview (right). yazi's `open` sends files
    /// here via `nvim --server $CONSPECTUS_NVIM --remote`, so one nvim collects
    /// every file instead of spawning an instance per open. Side effects: starts
    /// nvim on `nvimSocketPath` (stale socket removed first); inserts the pane.
    func addEditorPane() {
        guard editorTerm == nil else { return }
        // Resolve nvim once so the ⌥-arrow split handoff can hit its RPC server
        // directly (no login shell per keystroke). Falls back to a plain pane
        // move if unresolved / missing.
        if nvimPath == nil {
            resolveOnLoginPath([LoginPathLookup(cmd: "nvim", missingWarning:
                "conspectus: `nvim` not found — the editor pane needs it") { [weak self] in self?.nvimPath = $0 }])
        }
        unlink(nvimSocketPath)                       // a crashed prior instance may have left it
        let e = makeTerm()
        editorTerm = e
        let pane = makeTermPane(e)
        editorPane = pane
        // Middle slot: between the left terminal and the (rightmost) preview.
        if previewAttached {
            split.addSubview(pane, positioned: .above, relativeTo: termPane)
        } else {
            split.addSubview(pane)
        }
        setEditorPaneRatios()
        // CONSPECTUS_FIFO lets nvim push its active file so the preview can
        // follow the editor (BufEnter → @EDITOR_FILE: path); the same FIFO yazi
        // uses for hovers, one line per message.
        launch(e, extraEnv: ["CONSPECTUS_FIFO": fifoPath], run: "nvim --listen \"\(nvimSocketPath)\"")
        window.makeFirstResponder(e)
        updateTitle()
        // A previewed PDF may already carry a resolved note — bring it into
        // the fresh editor (openInEditor retries while nvim is still starting).
        lastEditorNotePush = nil
        pushNoteToEditor()
    }

    @objc func toggleEditorPane() { editorTerm == nil ? addEditorPane() : removeEditorPane() }

    /// Remove the middle editor pane and stop its nvim. Mirrors
    /// `removeSecondPane`: if this would leave a lone terminal (no preview,
    /// no second yazi), bring the preview back. Side effects: kills nvim,
    /// unlinks the socket so yazi's `open` falls back to the normal opener.
    func removeEditorPane() {
        guard let e = editorTerm else { return }
        editorTerm = nil
        editorPane?.removeFromSuperview()
        editorPane = nil
        e.terminate()
        unlink(nvimSocketPath)          // socket gone -> yazi `open` reverts to the opener
        if previewAttached || term2 != nil {
            redistributePanes()
        } else {
            attachPreview()             // a lone terminal defeats the app's purpose
        }
        window.makeFirstResponder(term)
        updateTitle()
    }

    /// yazi | nvim | preview widths: the editor gets the most room, yazi the
    /// least, and the preview the same share as everywhere else. Falls back to
    /// the standard distribution if the layout isn't the expected three panes.
    func setEditorPaneRatios() {
        guard split.subviews.count == 3 else { redistributePanes(); return }
        let w = split.frame.width
        split.setPosition((w * 0.25).rounded(), ofDividerAt: 0)   // yazi | editor
        split.setPosition((w * terminalSplitFraction).rounded(), ofDividerAt: 1)  // editor | preview
    }

    func removeSecondPane() {
        guard let t2 = term2 else { return }
        term2 = nil
        term2Pane?.removeFromSuperview()
        term2Pane = nil
        t2.terminate()
        if previewAttached {
            redistributePanes()      // preview never left the window — no rebuild needed
        } else {
            attachPreview()     // a lone terminal defeats the app's purpose
        }
        window.makeFirstResponder(term)
        updateTitle()
    }

    /// Remove the preview pane. The QLPreviewView auto-closes as soon as it
    /// leaves the window (its remote Quick Look extension is torn down), which
    /// is why `update` must never touch it while detached and `attachPreview`
    /// must rebuild it.
    func detachPreview() {
        guard previewAttached else { return }
        stopWatchingPreviewFile()   // nothing visible to keep fresh
        if previewPinned { previewPinned = false; pinMenuItem?.state = .off }  // pin is meaningless with no pane
        rightContainer.removeFromSuperview()
        redistributePanes()
        updateTitle()
    }

    /// Re-attach the preview as the rightmost pane, rebuild the auto-closed
    /// QLPreviewView, and restore the last hovered item.
    func attachPreview() {
        guard !previewAttached else { return }
        split.addSubview(rightContainer)
        rebuildPreview()
        redistributePanes()
        refreshCurrentPreview()   // dedup-free: the palette may have changed while detached
        updateTitle()
    }

    /// Re-distribute the pane widths after a pane was added or removed: the
    /// preview (always rightmost) keeps `previewSplitFraction` of the width and
    /// the terminal panes share the rest equally — so toggling ⌘D/⌘E never
    /// silently resizes the preview. With no preview attached there is nothing
    /// to reserve and the terminals divide the full width evenly.
    func redistributePanes() {
        let n = split.subviews.count
        guard n > 1 else { return }
        let w = split.frame.width
        let termCount = previewAttached ? n - 1 : n
        let termWidth = (w - (previewAttached ? w * previewSplitFraction : 0)) / CGFloat(termCount)
        // setPosition takes the divider's x — the running sum of the panes left
        // of it. Only the terminal dividers are set; the preview gets the rest.
        for i in 0..<(n - 1) {
            split.setPosition((termWidth * CGFloat(i + 1)).rounded(), ofDividerAt: i)
        }
    }

    /// Which `split` pane holds the keyboard focus — maps the first responder
    /// to its container among `split.subviews`. nil if focus isn't in the row.
    func focusedSplitPaneIndex() -> Int? {
        let fr = window.firstResponder
        let target: NSView?
        if previewHasFocus(fr)                 { target = rightContainer }
        else if fr === term                    { target = termPane }
        else if let t2 = term2, fr === t2      { target = term2Pane }
        else if let e = editorTerm, fr === e   { target = editorPane }
        else                                   { target = nil }
        guard let t = target else { return nil }
        return split.subviews.firstIndex(of: t)
    }

    /// Grow (delta > 0) or shrink (delta < 0) the focused pane's width by moving
    /// the divider on its right edge — or, for the rightmost pane, the one on
    /// its left. The split delegate clamps to `minPane`, so nothing collapses.
    /// WezTerm-style keyboard resize; the divider stays draggable too. No-op if
    /// focus isn't on a pane, or there's only one pane.
    func resizeFocusedPane(by delta: CGFloat) {
        let n = split.subviews.count
        guard n > 1, let idx = focusedSplitPaneIndex() else { return }
        if idx < n - 1 {
            split.setPosition(split.subviews[idx].frame.maxX + delta, ofDividerAt: idx)
        } else {
            split.setPosition(split.subviews[idx - 1].frame.maxX - delta, ofDividerAt: idx - 1)
        }
    }

    @objc func growFocusedPane()   { resizeFocusedPane(by:  paneResizeStep) }
    @objc func shrinkFocusedPane() { resizeFocusedPane(by: -paneResizeStep) }

    func updateTitle() {
        switch (term2 != nil, previewAttached) {
        case (true, true):  window.title = "conspectus — triple"
        case (true, false): window.title = "conspectus — split"
        default:            window.title = "conspectus"
        }
        updateFocusBorders()   // pane set changed — the indicator set changes with it
        styleTitlebarButtons()
    }

    // MARK: NSSplitViewDelegate — window resize must not collapse a pane.
    // Keep the panes' ratios and enforce a minPane minimum per pane (also caps
    // divider dragging via the constrain methods). Works for 1–3 panes.
    func splitView(_ sv: NSSplitView, resizeSubviewsWithOldSize oldSize: NSSize) {
        if sv === outerSplit { layoutOuterPanes(); return }
        let n = sv.subviews.count
        guard n > 1 else { sv.adjustSubviews(); return }
        let total = sv.frame.width - CGFloat(n - 1) * sv.dividerThickness
        let oldTotal = oldSize.width - CGFloat(n - 1) * sv.dividerThickness
        // Scale each pane by the old ratio, clamp to the minimum, and put any
        // rounding/clamping slack into the last pane.
        var widths: [CGFloat]
        if oldTotal > 0 {
            widths = sv.subviews.map { max(minPane, total * ($0.frame.width / oldTotal)) }
        } else {
            widths = Array(repeating: total / CGFloat(n), count: n)
        }
        widths[n - 1] += total - widths.reduce(0, +)
        var x: CGFloat = 0
        for (i, v) in sv.subviews.enumerated() {
            v.frame = NSRect(x: x, y: 0, width: widths[i], height: sv.frame.height)
            x += widths[i] + sv.dividerThickness
        }
    }

    func splitView(_ sv: NSSplitView, constrainMinCoordinate p: CGFloat, ofSubviewAt i: Int) -> CGFloat {
        if sv === outerSplit { return max(p, minPane) }   // pane area keeps ≥ minPane height
        // Left of divider i sit panes 0…i and i dividers.
        return max(p, CGFloat(i + 1) * minPane + CGFloat(i) * sv.dividerThickness)
    }

    func splitView(_ sv: NSSplitView, constrainMaxCoordinate p: CGFloat, ofSubviewAt i: Int) -> CGFloat {
        if sv === outerSplit { return min(p, sv.frame.height - minTermHeight - sv.dividerThickness) }
        // Right of divider i sit panes i+1…n-1, each needing minPane + divider.
        let n = CGFloat(sv.subviews.count)
        return min(p, sv.frame.width - (n - 1 - CGFloat(i)) * (minPane + sv.dividerThickness))
    }
}
