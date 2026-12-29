import AppKit
import Testing
@testable import Peek

@Suite(.serialized)
@MainActor
struct FloatingCardTests {
    @Test func unopenedCardTucksEvenWhenHoveredAndItsHandleSurvivesRelayout() async throws {
        _ = NSApplication.shared
        let stack = CardStack()
        var item = PeekItem(id: UUID().uuidString, created: Date(), source: "Test", files: [])
        let id = item.id
        defer { stack.sync([]); Thumbs.forget(id) }
        await withCheckedContinuation { continuation in
            Thumbs.load(item) { _ in continuation.resume() }
        }
        stack.sync([item])
        stack.pointerEntered(force: true)
        #expect(stack.stackHovered)
        item.created = Date().addingTimeInterval(-301)
        stack.sync([item])
        #expect(stack.mode == .tucked)
        #expect(!stack.peeking)
        #expect(!stack.cards[0].shown)
        #expect(!stack.cards[0].model.item.seen)

        let number = try #require(stack.snapshot()["tabWindow"] as? Int)
        let handle = try #require(NSApp.window(withWindowNumber: number) as? CardPanel)
        let screen = try #require(handle.screen)
        #expect(handle.isVisible)
        #expect(handle.frame.size == EdgeTab.size)
        #expect(handle.frame.maxX == screen.visibleFrame.maxX)
        handle.orderOut(nil)
        stack.relayout()
        #expect(handle.isVisible)

        let button = try #require(handle.contentView?.subviews.compactMap { $0 as? ControlInteractionView }.first)
        #expect(button.accessibilityPerformPress())
        #expect(stack.mode == .normal)
        #expect(stack.cards[0].panel.isVisible)
        stack.tuck()
        stack.pointerEntered(force: true)
        #expect(stack.peeking)
        #expect(stack.cards[0].panel.isVisible)
    }

    @Test func titleBarDragMovesWholeStackAndKeepsItOnScreen() async throws {
        _ = NSApplication.shared
        let defaults = UserDefaults.standard
        let keys = ["stackOffsetX", "stackOffsetY"]
        let previous = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, previous) { defaults.set(value, forKey: key) }
        }
        Prefs.setStackOffset(.zero)
        let stack = CardStack()
        let item = PeekItem(id: UUID().uuidString, created: Date(), source: "Test", files: [])
        defer { stack.sync([]); Thumbs.forget(item.id) }
        await withCheckedContinuation { continuation in
            Thumbs.load(item) { _ in continuation.resume() }
        }
        stack.sync([item])
        let card = try #require(stack.cards.first)
        let screen = try #require(card.panel.screen)
        let vf = screen.visibleFrame
        let home = card.targetFrame
        #expect(home.maxX == vf.maxX - CardMetrics.edge)
        #expect(home.maxY == vf.maxY - CardMetrics.top)

        // The title bar is the top 40 points of the card, without the close button.
        let bars = card.dragRects
        #expect(bars.contains { $0.maxY == home.height && $0.minY == home.height - 40 })
        #expect(bars.allSatisfy { $0.maxY <= home.height })
        let close = card.closeRect
        #expect(!bars.contains { $0.intersects(close) })
        // A card at the back of the deck has no title bar.
        card.setShell(true)
        #expect(card.dragRects.isEmpty)
        card.setShell(false)

        // Left and down: the pointer went 300 left and 50 down (screen Y drops when it moves down).
        stack.moveStack(by: NSPoint(x: -300, y: -50))
        #expect(card.targetFrame.maxX == home.maxX - 300)
        #expect(card.targetFrame.maxY == home.maxY - 50)
        #expect(Prefs.stackOffset == CGPoint(x: 300, y: 50))
        stack.moveStackEnded()
        stack.tuck()
        let handleNumber = try #require(stack.snapshot()["tabWindow"] as? Int)
        let handle = try #require(NSApp.window(withWindowNumber: handleNumber) as? CardPanel)
        #expect(handle.frame.maxX == vf.maxX - 300)
        #expect(handle.frame.maxY == vf.maxY - CardMetrics.top - 50)

        stack.untuck()
        // Far past the top-left corner (pointer far left and far up): stops at the screen's left and top edges.
        stack.moveStack(by: NSPoint(x: -100_000, y: 100_000))
        #expect(card.targetFrame.minX == vf.minX)
        #expect(card.targetFrame.maxY == vf.maxY - CardMetrics.top)
        stack.moveStackEnded()
        stack.moveStack(by: NSPoint(x: -100_000, y: -100_000))
        // Far past the bottom-left corner: stops at the screen's left and bottom edges.
        #expect(card.targetFrame.minX == vf.minX)
        #expect(card.targetFrame.minY == vf.minY)
        stack.relayout()
        #expect(card.targetFrame.minX == vf.minX)
        #expect(card.targetFrame.minY == vf.minY)

        // The card's own menu puts the stack back.
        let menu = card.contextMenu()
        let index = menu.indexOfItem(withTitle: L10n.tr("复位卡片位置", "Reset Card Position"))
        try #require(index >= 0)
        menu.performActionForItem(at: index)
        #expect(Prefs.stackOffset == .zero)
        #expect(card.targetFrame == home)
        // The status menu offers the same reset only while the stack is moved.
        let status = StatusMenu()
        let rows = NSMenu()
        status.menuNeedsUpdate(rows)
        #expect(rows.item(withTitle: L10n.tr("复位卡片位置", "Reset Card Position")) == nil)
        Prefs.setStackOffset(CGPoint(x: 20, y: 20))
        status.menuNeedsUpdate(rows)
        #expect(rows.item(withTitle: L10n.tr("复位卡片位置", "Reset Card Position")) != nil)
        // Two events of one drag: both measure from the press, so the stack does not run away.
        Prefs.setStackOffset(.zero)
        stack.moveStack(by: NSPoint(x: -100, y: 0))
        stack.moveStack(by: NSPoint(x: -120, y: 0))
        #expect(Prefs.stackOffset == CGPoint(x: 120, y: 0))
        // The next drag starts from where this one stopped.
        stack.moveStackEnded()
        stack.moveStack(by: NSPoint(x: -100, y: 0))
        #expect(Prefs.stackOffset == CGPoint(x: 220, y: 0))
        stack.resetPosition()
        #expect(Prefs.stackOffset == .zero)
        #expect(card.targetFrame == home)
    }

    @Test func backgroundViewerAllowsNewCardsOnTheRight() async throws {
        _ = NSApplication.shared
        let app = App()
        let viewer = Viewer()
        viewer.app = app
        viewer.takesKey = false

        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            NSColor.systemBlue.setFill()
            rect.fill()
            return true
        }
        let file = PeekFile(name: "sample.tiff", stored: "sample.tiff", original: "")
        let first = PeekItem(id: UUID().uuidString, created: Date(), source: "Test", files: [file])
        let second = PeekItem(id: UUID().uuidString, created: Date(), source: "Test", files: [file])
        defer {
            app.cards.sync([])
            for item in [first, second] {
                Thumbs.forget(item.id)
                try? FileManager.default.removeItem(at: item.dir)
            }
        }
        let data = try #require(image.tiffRepresentation)
        for item in [first, second] {
            let url = try #require(item.urls.first)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
            await withCheckedContinuation { continuation in
                Thumbs.load(item) { _ in continuation.resume() }
            }
        }

        app.cards.sync([first])
        let firstCard = try #require(app.cards.cards.first)
        viewer.show(first, from: firstCard.targetFrame)
        let window = try #require(NSApp.windows.compactMap { $0 as? ViewerWindow }.first { $0.viewer === viewer })
        defer { window.close() }
        #expect(firstCard.panel.isVisible)

        window.becomeKey()
        #expect(!firstCard.panel.isVisible)
        window.resignKey()
        #expect(window.isVisible)
        #expect(firstCard.panel.isVisible)

        app.cards.sync([second, first])
        let delivered = try #require(app.cards.cards.first)
        try await waitForPanelAnimation {
            delivered.panel.alphaValue == 1 && delivered.panel.frame == delivered.targetFrame
        }
        let screen = try #require(delivered.panel.screen)
        #expect(delivered.id == second.id)
        #expect(delivered.panel.isVisible)
        #expect(delivered.panel.alphaValue == 1)
        #expect(delivered.panel.frame.maxX == screen.visibleFrame.maxX - CardMetrics.edge)
        #expect(delivered.panel.frame.maxY == screen.visibleFrame.maxY - CardMetrics.top)
        #expect(!delivered.panel.isKeyWindow)
    }

    @Test func closingPreviewImmediatelyDismissesCard() async throws {
        _ = NSApplication.shared
        let app = App()
        app.cards.app = app
        let viewer = Viewer()
        viewer.app = app
        viewer.takesKey = false

        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            NSColor.systemGreen.setFill()
            rect.fill()
            return true
        }
        let file = PeekFile(name: "close-fast.tiff", stored: "close-fast.tiff", original: "")
        let item = PeekItem(id: UUID().uuidString, created: Date(), source: "Test", files: [file])
        defer {
            app.cards.sync([])
            Thumbs.forget(item.id)
            try? FileManager.default.removeItem(at: item.dir)
        }
        let data = try #require(image.tiffRepresentation)
        let url = try #require(item.urls.first)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
        try Store.save(item)
        await withCheckedContinuation { continuation in
            Thumbs.load(item) { _ in continuation.resume() }
        }

        app.reload()
        let card = try #require(app.cards.cards.first { $0.id == item.id })
        viewer.show(item, from: card.targetFrame)
        let window = try #require(NSApp.windows.compactMap { $0 as? ViewerWindow }.first { $0.viewer === viewer })
        defer { window.close() }
        window.becomeKey()
        #expect(!card.panel.isVisible)

        let started = ContinuousClock.now
        viewer.close()
        try await waitForPanelAnimation { !window.isVisible && !viewer.isOpen }
        let elapsed = ContinuousClock.now - started

        #expect(elapsed < .seconds(1))
        #expect(!app.cards.cards.contains { $0.id == item.id })
        #expect(app.items.first { $0.id == item.id }?.dismissed == true)
        #expect(!card.panel.isVisible)
    }
}

@MainActor
func waitForPanelAnimation(_ finished: () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(5)
    while !finished(), ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(20))
    }
    try #require(finished())
}
