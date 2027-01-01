//
//  ReferenceHover.swift
//  TexLab
//

import AppKit
import CoreGraphics
import Foundation

// External TexLab specialist
/// Shows what a reference or citation points to in a popover beside it, once the pointer has
/// rested on it for a moment, in both editors. The popover never takes the keyboard. It stays
/// while the pointer is on the reference or in the popover, and goes with the first key,
/// click, scroll or change of the text.
final class ReferenceHover {
    /// How long the pointer rests before the popover shows.
    static let delay: TimeInterval = 0.5
    /// How much longer it can wait for formulas, rather than show their source first.
    private static let patience: TimeInterval = 0.7
    /// How long the pointer can be away, on its way from the reference to the popover.
    private static let grace: TimeInterval = 0.25
    private static let gap: CGFloat = 4

    /// A reference under the pointer.
    private struct Target: Equatable {
        var use: ReferenceUse
        /// What is drawn for it: the characters of the command, or the chip in their place.
        var range: NSRange
    }

    private unowned let textView: SourceTextView
    weak var previewer: ReferencePreviewer?
    /// Where the pointer is on screen, and the mouse buttons held down; replaced in tests.
    var pointerLocation: () -> NSPoint = { NSEvent.mouseLocation }
    var pressedButtons: () -> Int = { NSEvent.pressedMouseButtons }

    private var target: Target?
    /// Where the pointer came to rest, and when the popover may show.
    private var restPoint = NSPoint.zero
    private var restEnd = Date.distantPast
    private var task: Task<Void, Never>?

    private var panel: CompletionPanel?
    /// Where the reference is on screen, a rectangle for each line it's on.
    private var anchors: [NSRect] = []
    private var timer: Timer?
    private var outsideSince: Date?
    private var eventMonitor: Any?
    private var observers: [NSObjectProtocol] = []

    init(textView: SourceTextView) {
        self.textView = textView
    }

    var isVisible: Bool { panel?.isVisible ?? false }

    // MARK: - Following the pointer

    /// Called as the pointer moves over the text.
    func pointerMoved() {
        let point = pointerLocation()
        if isVisible, panel?.frame.contains(point) == true { return }
        guard let found = reference(at: point) else {
            // A shown popover closes in its own time; the pointer may be on its way to it.
            if !isVisible { close() }
            return
        }
        if found == target {
            // Moving within it, slowly: the wait starts over without looking everything up again.
            if !isVisible, hypot(point.x - restPoint.x, point.y - restPoint.y) > 4 {
                restPoint = point
                restEnd = Date(timeIntervalSinceNow: Self.delay)
            }
            return
        }
        close()
        target = found
        restPoint = point
        restEnd = Date(timeIntervalSinceNow: Self.delay)
        observe()
        task = Task { [weak self] in await self?.prepare(found) }
    }

    /// Gathers what the reference points to while the pointer rests, and shows it.
    private func prepare(_ found: Target) async {
        // Not for each one the pointer passes on its way.
        try? await Task.sleep(for: .milliseconds(150))
        guard !Task.isCancelled, let previewer else { return }
        let previews = await previewer.previews(for: found.use)
        guard !Task.isCancelled, !previews.isEmpty else { return }
        var artwork = previewer.availableArtwork(for: previews)
        var loading: Task<Void, Never>?
        var isLoading = false
        if !artwork.isComplete(for: previews) {
            isLoading = true
            loading = Task {
                let all = await previewer.artwork(for: previews)
                artwork = all
                isLoading = false
            }
        }
        while !Task.isCancelled, restEnd > Date() || (isLoading && restEnd.addingTimeInterval(Self.patience) > Date()) {
            try? await Task.sleep(for: .milliseconds(30))
        }
        guard !Task.isCancelled, target == found, pressedButtons() == 0, reference(at: pointerLocation()) == found else {
            loading?.cancel()
            return
        }
        show(previews, artwork: artwork)
        guard let loading, isLoading else { return }
        await withTaskCancellationHandler {
            await loading.value
        } onCancel: {
            loading.cancel()
        }
        guard !Task.isCancelled, target == found, isVisible else { return }
        show(previews, artwork: artwork)
    }

    /// The reference drawn at a point of the screen.
    private func reference(at screenPoint: NSPoint) -> Target? {
        guard previewer != nil, UserDefaults.standard.bool(forKey: SettingsKey.previewsReferences), pressedButtons() == 0,
              !textView.completionPopup.isVisible, !textView.hasMarkedText(), !textView.isHiddenOrHasHiddenAncestor,
              let window = textView.window, window.attachedSheet == nil,
              let manager = textView.presentationLayoutManager, let container = textView.textContainer,
              let storage = textView.textStorage, storage.length > 0, storage.editedMask.isEmpty else { return nil }
        let point = textView.convert(window.convertPoint(fromScreen: screenPoint), from: nil)
        guard textView.visibleRect.contains(point) else { return nil }
        let text = storage.mutableString

        let inText = NSPoint(x: point.x - textView.textContainerOrigin.x, y: point.y - textView.textContainerOrigin.y)
        let glyph = manager.glyphIndex(for: inText, in: container)
        // The nearest character, unless the pointer is past the end of the line.
        guard manager.numberOfGlyphs > 0, manager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container).insetBy(dx: -1, dy: 0).contains(inText) else { return nil }
        let character = manager.characterIndexForGlyph(at: glyph)
        // Found from the layout: the layout manager only knows where the drawings it has drawn
        // since the last change are.
        if let replacement = manager.replacement(containing: character) {
            // A chip is one drawing for all its keys.
            guard case .label(let label, _) = replacement.kind, case .chip = label.kind,
                  let use = ReferenceUse.at(replacement.range.location, in: text), NSEqualRanges(use.range, replacement.range) else { return nil }
            return Target(use: use, range: replacement.range)
        }
        guard character < storage.length else { return nil }
        // Examples of LaTeX in verbatim text aren't references.
        if let kind = storage.attribute(.texLabSyntax, at: character, effectiveRange: nil) as? Int,
           kind == SyntaxKind.verbatim.rawValue || kind == SyntaxKind.comment.rawValue { return nil }
        guard let use = ReferenceUse.at(character, in: text)?.narrowed(to: character) else { return nil }
        return Target(use: use, range: use.range)
    }

    // MARK: - Showing

    private func show(_ previews: [ReferencePreview], artwork: ReferenceArtwork) {
        guard let window = textView.window, let previewer, let target else { return }
        let anchors = screenRects(of: target.range)
        guard let hovered = anchors.first(where: { $0.insetBy(dx: -3, dy: -3).contains(pointerLocation()) }) ?? anchors.first else { return }
        let whole = anchors.reduce(hovered) { $0.union($1) }
        self.anchors = anchors

        // Off every screen there is only the window to keep to.
        let screen = (window.screen?.visibleFrame ?? window.frame).insetBy(dx: 4, dy: 4)
        let wasVisible = isVisible
        let below = whole.minY - Self.gap - screen.minY
        let above = screen.maxY - whole.maxY - Self.gap
        func make(_ height: CGFloat) -> ReferencePreviewView {
            ReferencePreviewView(previews, artwork: artwork, maximumSize: CGSize(width: screen.width, height: min(height, 560)), name: previewer.name) { [weak self] preview in
                self?.close()
                previewer.go(to: preview)
            }
        }
        // Below it, or above where there isn't room; and it stays on its side when formulas
        // arrive and it grows, away from the reference.
        var view = make(max(below, above))
        let goesBelow: Bool
        if wasVisible, let frame = panel?.frame {
            goesBelow = frame.midY < whole.midY
            view = make(goesBelow ? below : above)
        } else {
            goesBelow = view.frame.height <= below || below >= above
        }
        let size = view.frame.size
        let origin = NSPoint(
            x: min(max(hovered.minX - 10, screen.minX), max(screen.maxX - size.width, screen.minX)).rounded(),
            y: (goesBelow ? whole.minY - Self.gap - size.height : whole.maxY + Self.gap).rounded(goesBelow ? .down : .up)
        )

        let panel = self.panel ?? makePanel()
        panel.appearance = textView.effectiveAppearance
        panel.contentView = view
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        if !wasVisible {
            let fades = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            view.alphaValue = fades ? 0 : 1
            window.addChildWindow(panel, ordered: .above)
            panel.orderFront(nil)
            if fades {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.12
                    view.animator().alphaValue = 1
                } completionHandler: { [weak panel] in
                    MainActor.assumeIsolated { panel?.invalidateShadow() }
                }
            }
        }
        panel.invalidateShadow()
        outsideSince = nil
        if timer == nil {
            // The pointer is followed by looking where it is: it can leave the text, the popover
            // and the window without an event for each.
            let timer = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.check() }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
    }

    /// Closes the popover once the pointer has left, or the text has moved under it.
    private func check() {
        guard isVisible, let panel, let target, textView.window != nil, !textView.isHiddenOrHasHiddenAncestor else {
            close()
            return
        }
        let current = screenRects(of: target.range)
        guard current.count == anchors.count, zip(current, anchors).allSatisfy({
            abs($0.minX - $1.minX) < 1 && abs($0.minY - $1.minY) < 1 && abs($0.width - $1.width) < 1
        }) else {
            close()
            return
        }
        let pointer = pointerLocation()
        let isInPopover = panel.frame.insetBy(dx: -Self.gap, dy: -Self.gap - 1).contains(pointer)
        if !isInPopover, pressedButtons() != 0 {
            close()
        } else if isInPopover || anchors.contains(where: { $0.insetBy(dx: -3, dy: -3).contains(pointer) }) {
            outsideSince = nil
        } else if let outsideSince {
            if Date().timeIntervalSince(outsideSince) > Self.grace { close() }
        } else {
            outsideSince = Date()
        }
    }

    /// Hides the popover, or stops waiting to show it.
    func close() {
        guard target != nil || isVisible else { return }
        task?.cancel()
        task = nil
        target = nil
        anchors = []
        outsideSince = nil
        timer?.invalidate()
        timer = nil
        if let eventMonitor { NSEvent.removeMonitor(eventMonitor) }
        eventMonitor = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        if let panel, panel.isVisible {
            panel.parent?.removeChildWindow(panel)
            panel.orderOut(nil)
        }
    }

    /// Where `range` is drawn, on screen, a rectangle for each line.
    private func screenRects(of range: NSRange) -> [NSRect] {
        guard let window = textView.window, let manager = textView.presentationLayoutManager, let container = textView.textContainer,
              let storage = textView.textStorage, storage.editedMask.isEmpty, NSMaxRange(range) <= storage.length else { return [] }
        let glyphs = manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        var rects: [NSRect] = []
        manager.enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: container) { rect, _ in
            rects.append(rect)
        }
        let origin = textView.textContainerOrigin
        return rects.filter { $0.width > 0 }.map { window.convertToScreen(textView.convert($0.offsetBy(dx: origin.x, dy: origin.y), to: nil)) }
    }

    private func makePanel() -> CompletionPanel {
        let panel = CompletionPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = true
        panel.hasShadow = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.animationBehavior = .none
        panel.collectionBehavior = [.transient, .ignoresCycle]
        self.panel = panel
        return panel
    }

    // MARK: - What closes it

    private func observe() {
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel, .magnify, .swipe]) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
            return event
        }
        let center = NotificationCenter.default
        func close(on name: Notification.Name, from object: AnyObject?) {
            observers.append(center.addObserver(forName: name, object: object, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.close() }
            })
        }
        if let clip = textView.enclosingScrollView?.contentView {
            clip.postsBoundsChangedNotifications = true
            clip.postsFrameChangedNotifications = true
            close(on: NSView.boundsDidChangeNotification, from: clip)
            close(on: NSView.frameDidChangeNotification, from: clip)
        }
        if let window = textView.window {
            for name in [NSWindow.didResignKeyNotification, NSWindow.willCloseNotification, NSWindow.willBeginSheetNotification, NSWindow.didMoveNotification, NSWindow.didMiniaturizeNotification] {
                close(on: name, from: window)
            }
        }
        close(on: NSApplication.didResignActiveNotification, from: nil)
        if let storage = textView.textStorage {
            // Typing, undo, and another file's text; colouring the text isn't a change.
            observers.append(center.addObserver(forName: NSTextStorage.didProcessEditingNotification, object: storage, queue: nil) { [weak self] notification in
                MainActor.assumeIsolated {
                    guard let self, self.textView.textStorage?.editedMask.contains(.editedCharacters) == true else { return }
                    self.close()
                }
            })
        }
    }

    private func handle(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown where event.window === panel && panel != nil:
            return
        case .scrollWheel where event.scrollingDeltaX == 0 && event.scrollingDeltaY == 0:
            // Fingers resting on a trackpad, which don't scroll.
            return
        default:
            close()
        }
    }
}
