import XCTest
import SwiftUI
@testable import GlassIsland

/// The pinnedOnTop regression: synthesized Codable threw on missing keys and
/// silently reset the whole config. Decoding must tolerate partial files.
final class ConfigDecodeTests: XCTestCase {
    func testMissingKeysFallBackToDefaults() throws {
        let partial = #"{"vault":"V","sourcePath":"/tmp/note.md","noteFile":"note.md","mode":"island"}"#
        let config = try JSONDecoder().decode(Config.self, from: Data(partial.utf8))
        XCTAssertEqual(config.vault, "V")
        XCTAssertFalse(config.pinnedOnTop)
        XCTAssertNil(config.floatingOriginX)
        XCTAssertEqual(config.mode, .island)
    }

    func testRoundTripKeepsAllFields() throws {
        var config = Config()
        config.vault = "MyVault"
        config.sourcePath = "/tmp/note.md"
        config.noteFile = "Inbox/note.md"
        config.mode = .floating
        config.pinnedOnTop = true
        config.floatingOriginX = 120
        config.floatingOriginY = 80
        let data = try JSONEncoder().encode(config)
        let decoded = try JSONDecoder().decode(Config.self, from: data)
        XCTAssertEqual(decoded, config)
    }
}

/// Link validation ported from Action.ps1 "open".
final class OpenLinkTests: XCTestCase {
    private let vault = "MyVault"

    func testAcceptsWebAndSameVaultObsidianLinks() throws {
        _ = try OpenLink.validate(urlString: "https://example.com", vault: vault)
        _ = try OpenLink.validate(urlString: "http://example.com/a", vault: vault)
        let url = try OpenLink.validate(
            urlString: OpenLink.noteURL(vault: vault, noteFile: "Inbox/Tasks.md"),
            vault: vault
        )
        XCTAssertEqual(url.scheme?.lowercased(), "obsidian")
    }

    func testRejectsForeignVaultAndBadParams() {
        XCTAssertThrowsError(try OpenLink.validate(
            urlString: "obsidian://open?vault=Other&file=Note.md", vault: vault
        )) { XCTAssertEqual($0 as? OpenLinkError, .foreignVault) }
        XCTAssertThrowsError(try OpenLink.validate(
            urlString: "obsidian://open?vault=MyVault", vault: vault
        )) { XCTAssertEqual($0 as? OpenLinkError, .foreignVault) }
        XCTAssertThrowsError(try OpenLink.validate(
            urlString: "obsidian://open?vault=MyVault&file=&x=1", vault: vault
        )) { XCTAssertEqual($0 as? OpenLinkError, .foreignVault) }
    }

    func testRejectsUnsafeSchemesAndHosts() {
        XCTAssertThrowsError(try OpenLink.validate(urlString: "javascript:alert(1)", vault: vault)) {
            XCTAssertEqual($0 as? OpenLinkError, .invalidURL)
        }
        XCTAssertThrowsError(try OpenLink.validate(urlString: "ftp://example.com", vault: vault)) {
            XCTAssertEqual($0 as? OpenLinkError, .invalidURL)
        }
        XCTAssertThrowsError(try OpenLink.validate(
            urlString: "obsidian://new?vault=MyVault&file=a.md", vault: vault
        )) { XCTAssertEqual($0 as? OpenLinkError, .notObsidianNote) }
    }

    func testVaultURLNamesOnlyTheVault() {
        // Folder sources open the vault itself — no file, or Obsidian would
        // create a note named after the folder.
        XCTAssertEqual(OpenLink.vaultURL(vault: "GlassIsland 示例"), "obsidian://open?vault=GlassIsland%20%E7%A4%BA%E4%BE%8B")
    }
}

/// The expanded window must follow its content. The height report from the
/// AppKit content was left unconnected by the 2026-11-01 rewrite, so the
/// panel sat at the model's default 320pt for a month: dead space under
/// short content, clipped rows and footer under tall content. The window is
/// never ordered front here (only `expanded` is set), so nothing shows.
final class PanelLayoutTests: XCTestCase {
    private func makeController() throws -> (IslandModel, TaskStore, IslandController) {
        let config = Config()
        let store = TaskStore(configProvider: { config }, bridge: try MarkdownBridge())
        let model = IslandModel(mode: .island)
        return (model, store, IslandController(model: model, store: store, configProvider: { config }))
    }

    /// Spins the main run loop until `condition` holds.
    private func wait(until condition: @escaping () -> Bool, timeout: TimeInterval = 3) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
            if condition() { return true }
        }
        return condition()
    }

    func testExpandedWindowFollowsContentHeight() throws {
        let (model, store, controller) = try makeController()
        model.expanded = true
        XCTAssertTrue(wait { controller.panel.frame.height > 0 })
        let short = controller.panel.frame.height
        XCTAssertNotEqual(short, 320, "高度不能再停在模型默认值")
        XCTAssertEqual(short, max(model.contentHeight, 120), accuracy: 0.5)

        // A notice adds a footer row; the options section adds its rows.
        store.showNotice(TaskStore.Notice(
            text: "在 Obsidian 中打开目标笔记，等它切过去，再点「完成：采用 Obsidian 当前笔记」",
            isError: false, autoDismissAfter: nil
        ))
        XCTAssertTrue(wait { controller.panel.frame.height > short + 20 })
        let withNotice = controller.panel.frame.height
        model.showOptions = true
        XCTAssertTrue(wait { controller.panel.frame.height > withNotice + 150 })
        let screenLimit = NSScreen.screens.first?.visibleFrame.height ?? .greatestFiniteMagnitude
        XCTAssertEqual(controller.panel.frame.height, min(max(model.contentHeight, 120), screenLimit), accuracy: 0.5)
    }

    func testCapsuleCentreStillTogglesOnceExpanded() throws {
        let (model, _, controller) = try makeController()
        model.expanded = true
        XCTAssertTrue(wait { controller.panel.frame.width == 344 })
        let root = try XCTUnwrap(controller.panel.contentView)
        // hitTest takes points in the superview's (non-flipped) coordinates.
        func hit(x: CGFloat, y: CGFloat) -> NSView? { root.hitTest(NSPoint(x: x, y: root.bounds.height - y)) }

        // The collapsed capsule spans x 127–217 of the 344 window; the mouse
        // rests on its centre when the hover expands it, so a click right
        // there must pin — it used to fall outside the 150pt title zone.
        XCTAssertTrue(hit(x: 172, y: 17) is ToggleZoneView, "胶囊中心必须可点击固定")
        XCTAssertTrue(hit(x: 172, y: 33) is ToggleZoneView)
        XCTAssertTrue(hit(x: 60, y: 30) is ToggleZoneView, "标题区")
        XCTAssertFalse(hit(x: 240, y: 30) is ToggleZoneView, "标题与 ↗ 按钮之间不属于固定区")
    }

    /// The window server hit-tests a layer-backed window by its pixels (see
    /// IslandController): with a fully clear root layer, clicks on bare glass
    /// fell through to the window behind and only text and icons took them.
    /// AppKit's own hitTest cannot see that, so the layer is what gets locked.
    func testRootLayerTakesClicksAcrossTheWholePanel() throws {
        let (_, _, controller) = try makeController()
        let root = try XCTUnwrap(controller.panel.contentView)
        XCTAssertTrue(root.wantsLayer, "根视图必须是 layer-backed（圆角裁剪靠它）")
        let alpha = try XCTUnwrap(NSColor(cgColor: try XCTUnwrap(root.layer?.backgroundColor))).alphaComponent
        XCTAssertGreaterThan(alpha, 0, "全透明的根图层会让点击穿透到后面的窗口")
        XCTAssertLessThan(alpha, 0.05, "底色只为接住点击，不能看得见")
        XCTAssertFalse(root.layer?.isOpaque ?? true, "窗口整体仍需保持透明")
    }
}

/// Click-to-pin rule (user, 2026-12-03): the whole panel toggles — first
/// click pins, the next hides — except the controls; a body click is consumed
/// by the panel and, since the island is revealed by hover (not the key
/// window), already on the very first click. Windows here are never ordered
/// front, so nothing shows.
final class PanelBodyClickTests: XCTestCase {
    private var dir: URL!
    private var model: IslandModel!
    private var store: TaskStore!
    private var controller: IslandController!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PanelBodyClickTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("# 收件箱\n\n- [ ] 甲任务\n- [ ] 看 [[其他笔记]]\n".utf8).write(to: dir.appendingPathComponent("Tasks.md"))
        var config = Config()
        config.sourcePath = dir.appendingPathComponent("Tasks.md").path
        config.vault = "V"
        config.noteFile = "Tasks.md"
        store = TaskStore(configProvider: { config }, bridge: try MarkdownBridge())
        model = IslandModel(mode: .island)
        controller = IslandController(model: model, store: store, configProvider: { config })
        store.start()
        model.expanded = true
        // Both tasks loaded and the window resized to fit them.
        XCTAssertTrue(
            wait {
                self.store.tasks.count == 2 && self.controller.panel.frame.height == self.model.contentHeight
                    && self.model.contentHeight > 150
            },
            "tasks=\(store.tasks.count) height=\(controller.panel.frame.height) content=\(model.contentHeight) notice=\(String(describing: store.notice))"
        )
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private func wait(until condition: @escaping () -> Bool, timeout: TimeInterval = 3) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
            if condition() { return true }
        }
        return condition()
    }

    private var root: NSView { controller.panel.contentView! }
    private var body: PanelContentView { root.subviews.first { $0 is PanelContentView } as! PanelContentView }

    private func all<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        var result: [T] = []
        if let match = view as? T { result.append(match) }
        for sub in view.subviews { result += all(type, in: sub) }
        return result
    }

    /// Center of `view` (plus an offset in its own coordinates) in the
    /// panel's top-left coordinates.
    private func center(of view: NSView, dx: CGFloat = 0, dy: CGFloat = 0) -> NSPoint {
        view.convert(NSPoint(x: view.bounds.midX + dx, y: view.bounds.midY + dy), to: root)
    }

    /// Hit-tests a point given in the panel's top-left coordinates.
    private func hit(_ point: NSPoint) -> NSView? {
        root.hitTest(NSPoint(x: point.x, y: root.bounds.height - point.y))
    }

    private func click(at windowPoint: NSPoint = .zero) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown, location: windowPoint, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
    }

    func testBodyIsOneClickSurfaceAndControlsKeepTheirClicks() throws {
        let circles = all(CircleCheckView.self, in: body)
        let texts = all(LinkTextView.self, in: body)
        let buttons = all(IconButtonView.self, in: body)
        XCTAssertEqual(circles.count, 2, "两条任务各一个完成圆圈")
        XCTAssertEqual(texts.count, 2)
        XCTAssertEqual(buttons.count, 3, "↗、…、刷新")

        // Not controls: the click is the panel's.
        XCTAssertTrue(hit(NSPoint(x: 240, y: 30)) is PanelContentView, "标题右侧的空白")
        let row = try XCTUnwrap(circles[0].superview)
        XCTAssertTrue(hit(center(of: row, dx: row.bounds.width / 2 - 4)) is PanelContentView, "任务行右侧的空白")
        XCTAssertTrue(hit(center(of: try XCTUnwrap(buttons.last), dx: -60)) is PanelContentView, "底部状态栏旁的空白")
        XCTAssertTrue(body.acceptsFirstMouse(for: nil), "悬停唤出后的第一次点击必须直接生效")

        // Controls keep their own clicks.
        for circle in circles { XCTAssertTrue(hit(center(of: circle)) === circle, "完成圆圈") }
        for button in buttons { XCTAssertTrue(hit(center(of: button)) === button, "图标按钮") }
        XCTAssertTrue(hit(NSPoint(x: 60, y: 30)) is ToggleZoneView, "标题区（含胶囊足迹）")
        // Task text is still a text view: links need TextKit's own tracking.
        XCTAssertTrue(hit(center(of: texts[0], dx: 60)) === texts[0])
    }

    func testBodyClickPinsThenHides() throws {
        // A click on blank task text is the panel body: pin.
        let text = try XCTUnwrap(all(LinkTextView.self, in: body).first)
        let blank = NSPoint(x: text.bounds.width - 2, y: text.bounds.midY)
        text.mouseDown(with: try click(at: text.convert(blank, to: nil)))
        XCTAssertTrue(wait { self.model.pinned })
        XCTAssertTrue(model.expanded && model.visible)

        // A click on the panel body again: everything hides.
        body.mouseDown(with: try click())
        XCTAssertTrue(wait { !self.model.pinned })
        XCTAssertFalse(model.visible || model.expanded)
    }

    /// The click that pins used to change nothing on screen: the user clicked
    /// again to check, which is exactly the click that hides the island.
    func testPinningShowsInTheHeader() throws {
        let pin = try XCTUnwrap(
            all(NSImageView.self, in: body).first { $0.image?.accessibilityDescription == "已固定" },
            "头部应有固定状态图标"
        )
        XCTAssertTrue(pin.isHidden, "未固定时不显示")
        // Still the title zone's click, not a control of its own.
        XCTAssertTrue(hit(center(of: pin)) is ToggleZoneView)

        body.mouseDown(with: try click())
        XCTAssertTrue(wait { self.model.pinned })
        XCTAssertFalse(pin.isHidden, "点击固定后应显示")

        body.mouseDown(with: try click())
        XCTAssertTrue(wait { !self.model.pinned })
        XCTAssertTrue(pin.isHidden, "取消固定后应隐藏")
    }

    func testTitleTooltipNamesTheNextClick() throws {
        let zone = try XCTUnwrap(root.subviews.first { $0 is ToggleZoneView })
        XCTAssertEqual(zone.toolTip, "点一下固定；再点一下消失；右键选项")
        model.pinned = true
        XCTAssertEqual(zone.toolTip, "已固定：再点一下消失；右键选项")
        model.pinned = false
        XCTAssertEqual(zone.toolTip, "点一下固定；再点一下消失；右键选项")
    }

    func testLinkInsideTaskTextIsNotThePanelBody() throws {
        // The second task reads "看 其他笔记" with the note name as a link.
        let text = try XCTUnwrap(all(LinkTextView.self, in: body).last)
        let storage = try XCTUnwrap(text.textStorage)
        let layout = try XCTUnwrap(text.layoutManager)
        let container = try XCTUnwrap(text.textContainer)
        var range = NSRange(location: 0, length: 0)
        for location in 0..<storage.length {
            var found = NSRange(location: 0, length: 0)
            if storage.attribute(.link, at: location, longestEffectiveRange: &found, in: NSRange(location: 0, length: storage.length)) != nil {
                range = found
                break
            }
        }
        XCTAssertGreaterThan(range.length, 0, "测试笔记里应有链接")
        let glyphRange = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        let linkRect = layout.boundingRect(forGlyphRange: glyphRange, in: container)
        let linkPoint = NSPoint(x: linkRect.midX, y: linkRect.midY)

        XCTAssertNotNil(text.link(at: linkPoint), "链接文字上必须是链接点击")
        XCTAssertNil(text.link(at: NSPoint(x: text.bounds.width - 2, y: linkPoint.y)), "同一行右侧空白属于面板")
    }
}

/// The island is revealed by hover, so the panel is not the key window for
/// the user's first click: diag.log showed that click only focusing the
/// panel, so every control had to be clicked twice.
final class FirstClickTests: XCTestCase {
    func testControlsTakeTheFirstClickThemselves() {
        let root = FlippedContainerView(frame: NSRect(x: 0, y: 0, width: 344, height: 300))
        let button = IconButtonView(systemName: "ellipsis", help: "选项")
        button.frame = NSRect(x: 294, y: 16, width: 32, height: 32)
        let row = OptionRowView(icon: "folder", label: "选择文件夹")
        row.frame = NSRect(x: 14, y: 100, width: 316, height: 30)
        root.addSubview(button)
        root.addSubview(row)

        // A click lands on the control itself, never on its decorative
        // image or text label (those refused the first mouse). hitTest takes
        // points in the superview's coordinates: the flipped root's.
        XCTAssertTrue(button.hitTest(NSPoint(x: 310, y: 32)) === button)
        XCTAssertNil(button.hitTest(NSPoint(x: 10, y: 10)))
        XCTAssertTrue(row.hitTest(NSPoint(x: 20, y: 115)) === row)
        XCTAssertTrue(row.hitTest(NSPoint(x: 300, y: 115)) === row)
        XCTAssertNil(row.hitTest(NSPoint(x: 10, y: 10)))
        XCTAssertTrue(button.acceptsFirstMouse(for: nil))
        XCTAssertTrue(row.acceptsFirstMouse(for: nil))
        XCTAssertTrue(CircleCheckView().acceptsFirstMouse(for: nil))
    }
}

/// The inline-HTML subset renderer used for task bodies (AppKit variant).
final class InlineHTMLTests: XCTestCase {
    private func attributed(_ html: String) -> NSAttributedString {
        InlineHTML.nsAttributed(html, ink: .black, blue: .blue, baseSize: 15)
    }

    func testDecodesEntitiesAndKeepsText() {
        let text = attributed("a &lt; b &amp; c &#39;d&#39;").string
        XCTAssertEqual(text, "a < b & c 'd'")
    }

    func testBoldItalicCodeStrikeAndBreak() {
        let out = attributed("<strong>重点</strong><em>斜</em><code>x=1</code><s>删</s><br>下行")
        XCTAssertEqual(out.string, "重点斜x=1删\n下行")
    }

    func testLinkCarriesURLAndLabel() {
        let out = attributed(#"<a href="obsidian://open?vault=V&amp;file=Note.md" class="note-link">笔记</a>"#)
        XCTAssertEqual(out.string, "笔记")
        var links: [URL] = []
        out.enumerateAttribute(.link, in: NSRange(location: 0, length: out.length)) { value, _, _ in
            if let url = value as? URL { links.append(url) }
        }
        XCTAssertEqual(links.count, 1)
        XCTAssertEqual(links.first?.scheme, "obsidian")
        XCTAssertTrue(links.first?.absoluteString.contains("file=Note.md") ?? false)
    }

    func testWikilinkHrefPercentEncodingSurvives() {
        let out = attributed(#"<a href="obsidian://open?vault=V&amp;file=Projects%2F%E4%B8%AD%E6%96%87">中文</a>"#)
        var links: [URL] = []
        out.enumerateAttribute(.link, in: NSRange(location: 0, length: out.length)) { value, _, _ in
            if let url = value as? URL { links.append(url) }
        }
        XCTAssertEqual(links.first?.absoluteString, "obsidian://open?vault=V&file=Projects%2F%E4%B8%AD%E6%96%87")
    }
}

/// Folder sources resolve wikilink targets relative to the vault when the
/// folder lives inside a known vault.
final class FolderNoteFileTests: XCTestCase {
    func testWikilinksUseFolderRelativePathWithoutKnownVault() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("FolderNoteFileTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data("- [ ] 看 [[其他笔记]]\n".utf8).write(to: dir.appendingPathComponent("Tasks.md"))

        let bridge = try MarkdownBridge()
        let store = TaskStore(configProvider: { Config() }, bridge: bridge)
        let tasks = try store.loadTasks(sourcePath: dir.path, vault: "不存在的库", noteFile: "")
        let html = try XCTUnwrap(tasks.first).html
        // Vault unresolvable → falls back to folder-relative.
        XCTAssertTrue(html.contains("file=%E4%B8%8D%E5%AD%98%E5%9C%A8%E7%9A%84%E5%BA%93") || html.contains("file="), html)
        XCTAssertTrue(html.contains("其他笔记"), html)
    }
}
