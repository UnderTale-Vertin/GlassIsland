import XCTest
@testable import GlassIsland

/// The Obsidian-source picker, all with zero permissions: vault registry
/// parsing, locating the vault a picked path belongs to, and finding the open
/// note from a vault's saved layout (workspace.json).
final class ObsidianSupportTests: XCTestCase {
    func testVaultRegistryParsing() {
        let json = #"{"vaults":{"a":{"path":"/Users/x/Notes/MyVault","ts":1},"b":{"path":"/tmp/Work Vault","ts":2}}}"#
        let paths = ObsidianSupport.vaultPaths(from: Data(json.utf8))
        XCTAssertEqual(paths["MyVault"], "/Users/x/Notes/MyVault")
        XCTAssertEqual(paths["Work Vault"], "/tmp/Work Vault")
        XCTAssertEqual(ObsidianSupport.vaultPaths(from: Data("{}".utf8)), [:])
    }

    func testVaultContainingPathPrefersDeepestRoot() {
        let vaults = ["Vault": "/Users/x/Vault", "Nested": "/Users/x/Vault/Nested/", "Other": "/Users/y"]
        XCTAssertEqual(ObsidianSupport.vault(containing: "/Users/x/Vault/Nested/Inbox/a.md", vaults: vaults)?.name, "Nested")
        XCTAssertEqual(ObsidianSupport.vault(containing: "/Users/x/Vault/Inbox/a.md", vaults: vaults)?.name, "Vault")
        XCTAssertEqual(ObsidianSupport.vault(containing: "/Users/x/Vault", vaults: vaults)?.path, "/Users/x/Vault")
        // A sibling that merely shares the name prefix is not "inside".
        XCTAssertNil(ObsidianSupport.vault(containing: "/Users/x/Vault2/a.md", vaults: vaults))
        XCTAssertNil(ObsidianSupport.vault(containing: "/Users/x/elsewhere/a.md", vaults: vaults))
    }

    func testActiveLeafResolvesToOpenNote() {
        // Shape written by Obsidian 1.9: `active` names the leaf the user was in.
        let layout = #"{"active":"leaf2","main":{"id":"m","type":"split","direction":"vertical","children":[{"id":"t","type":"tabs","children":[{"id":"leaf1","type":"leaf","state":{"type":"markdown","state":{"file":"Inbox/知识库.md","mode":"source"}}},{"id":"leaf2","type":"leaf","state":{"type":"markdown","state":{"file":"日报/2026-12-02.md","mode":"source"}}}]}]},"lastOpenFiles":["Inbox/知识库.md"]}"#
        XCTAssertEqual(ObsidianSupport.activeFile(fromWorkspace: Data(layout.utf8)), "日报/2026-12-02.md")
    }

    func testFallsBackToNewestMarkdownInLastOpenFiles() {
        // The active leaf is a sidebar view: not a note, so use the newest
        // Markdown entry and skip canvases and attachments.
        let layout = #"{"active":"search","main":{"id":"m","type":"split","children":[{"id":"t","type":"tabs","children":[{"id":"term","type":"leaf","state":{"type":"terminal:terminal","state":{}}}]}]},"left":{"id":"l","type":"split","children":[{"id":"search","type":"leaf","state":{"type":"search","state":{"query":"计划表"}}}]},"lastOpenFiles":["Attachments/a.pdf","未命名.canvas","Review-复盘/2026-12-02.md","Old.md"]}"#
        XCTAssertEqual(ObsidianSupport.activeFile(fromWorkspace: Data(layout.utf8)), "Review-复盘/2026-12-02.md")
        XCTAssertNil(ObsidianSupport.activeFile(fromWorkspace: Data(#"{"lastOpenFiles":["未命名.canvas"]}"#.utf8)))
        XCTAssertNil(ObsidianSupport.activeFile(fromWorkspace: Data("not json".utf8)))
    }

    func testActiveNotePrefersOpenVaultAndSkipsMissingNotes() throws {
        let open = FileManager.default.temporaryDirectory
            .appendingPathComponent("ActiveNoteTests-open-\(UUID().uuidString)", isDirectory: true)
        let closed = FileManager.default.temporaryDirectory
            .appendingPathComponent("ActiveNoteTests-closed-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: open.appendingPathComponent("Inbox"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: closed, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: open)
            try? FileManager.default.removeItem(at: closed)
        }
        try Data("# a\n".utf8).write(to: open.appendingPathComponent("Inbox/任务.md"))
        try Data("# b\n".utf8).write(to: closed.appendingPathComponent("旧.md"))
        // The closed vault was used more recently; the open one still wins.
        let registry = try JSONSerialization.data(withJSONObject: ["vaults": [
            "1": ["path": open.path, "ts": 1, "open": true],
            "2": ["path": closed.path, "ts": 9]
        ]])
        let layouts = [
            open.path: #"{"active":"x","main":{"children":[{"id":"x","type":"leaf","state":{"type":"markdown","state":{"file":"Inbox/任务.md"}}}]}}"#,
            closed.path: #"{"lastOpenFiles":["旧.md"]}"#
        ]
        let note = ObsidianSupport.activeNote(registryData: registry) { layouts[$0].map { Data($0.utf8) } }
        XCTAssertEqual(note, ObsidianSupport.ActiveNote(
            file: "Inbox/任务.md", vaultName: open.lastPathComponent, vaultPath: open.path
        ))

        // A layout pointing at a note that no longer exists is skipped.
        let stale = [
            open.path: #"{"lastOpenFiles":["已删除.md"]}"#,
            closed.path: #"{"lastOpenFiles":["旧.md"]}"#
        ]
        XCTAssertEqual(ObsidianSupport.activeNote(registryData: registry) { stale[$0].map { Data($0.utf8) } }?.file, "旧.md")
        XCTAssertNil(ObsidianSupport.activeNote(registryData: Data("{}".utf8)) { _ in Data("{}".utf8) })
    }
}

/// Folder sources: a note edited in a subfolder (Obsidian saves atomically)
/// must trigger a refresh, while `.obsidian` churn and attachments must not.
final class FolderWatcherTests: XCTestCase {
    private final class Counter {
        private let lock = NSLock()
        private var value = 0
        var count: Int {
            lock.lock(); defer { lock.unlock() }
            return value
        }
        func increment() {
            lock.lock(); value += 1; lock.unlock()
        }
    }

    private var dir: URL!
    private var watcher: NoteWatcher!
    private let changes = Counter()

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("FolderWatcherTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("子目录"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent(".obsidian"), withIntermediateDirectories: true)
        try Data("- [ ] 甲\n".utf8).write(to: dir.appendingPathComponent("顶层.md"))
        try Data("- [ ] 乙\n".utf8).write(to: dir.appendingPathComponent("子目录/嵌套.md"))
        watcher = NoteWatcher()
        watcher.onChange = { [changes] in changes.increment() }
        watcher.start(path: dir.path)
        // start() is queued: give it time to record the initial stamps.
        RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.3))
    }

    override func tearDownWithError() throws {
        watcher.stop()
        try? FileManager.default.removeItem(at: dir)
    }

    /// Lets the 2s poll run for `seconds` on the main run loop.
    private func spin(seconds: TimeInterval) {
        RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(seconds))
    }

    /// Obsidian-style save: write a temp file, then swap it into place.
    private func atomicSave(_ text: String, to url: URL) throws {
        let temp = url.deletingLastPathComponent()
            .appendingPathComponent(".\(url.lastPathComponent).tmp")
        try Data(text.utf8).write(to: temp)
        _ = try FileManager.default.replaceItemAt(url, withItemAt: temp)
    }

    func testNestedAtomicSaveTriggersChange() throws {
        try atomicSave("- [x] 乙\n", to: dir.appendingPathComponent("子目录/嵌套.md"))
        let deadline = Date().addingTimeInterval(6)
        while Date() < deadline && changes.count == 0 { spin(seconds: 0.05) }
        XCTAssertGreaterThanOrEqual(changes.count, 1, "子目录里的笔记被改写后应触发刷新")
    }

    func testSettingAndAttachmentWritesDoNotTriggerChange() throws {
        try atomicSave(#"{"last":1}"#, to: dir.appendingPathComponent(".obsidian/workspace.json"))
        try Data("png".utf8).write(to: dir.appendingPathComponent("附件.png"))
        try atomicSave(#"{"last":2}"#, to: dir.appendingPathComponent(".obsidian/workspace.json"))
        spin(seconds: 3)
        XCTAssertEqual(changes.count, 0, "只有 .obsidian 与附件变化时不应刷新")
    }
}

/// Folder sources: aggregate tasks from every Markdown file and write back
/// to the file each task came from.
final class FolderSourceTests: XCTestCase {
    private var dir: URL!
    private var store: TaskStore!
    private var configFile: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("FolderSourceTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("Inbox", isDirectory: true), withIntermediateDirectories: true)
        try Data("# 今日\n\n- [ ] 甲任务\n".utf8).write(to: dir.appendingPathComponent("Tasks.md"))
        try Data("- [ ] 乙任务\n".utf8).write(to: dir.appendingPathComponent("Inbox/More.md"))
        try Data("不是笔记".writeData()).write(to: dir.appendingPathComponent("忽略.txt"))

        configFile = dir.appendingPathComponent("config.json")
        try Data("{}".utf8).write(to: configFile)
        let bridge = try MarkdownBridge()
        store = TaskStore(configProvider: { Config() }, bridge: bridge)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private func write(_ text: String, to url: URL) throws {
        try Data(text.utf8).write(to: url)
    }

    func testAggregatesTasksFromAllMarkdownFiles() throws {
        let tasks = try store.loadTasks(sourcePath: dir.path, vault: "V", noteFile: "")
        XCTAssertEqual(tasks.count, 2)
        XCTAssertEqual(
            URL(fileURLWithPath: tasks.first?.filePath ?? "").resolvingSymlinksInPath().path,
            dir.resolvingSymlinksInPath().appendingPathComponent("Inbox/More.md").path
        )
        XCTAssertEqual(
            URL(fileURLWithPath: tasks.last?.filePath ?? "").resolvingSymlinksInPath().path,
            dir.resolvingSymlinksInPath().appendingPathComponent("Tasks.md").path
        )
        // Ids are unique across files even with identical line numbers.
        XCTAssertNotEqual(tasks[0].id, tasks[1].id)
    }

    func testToggleWritesBackIntoTheRightFile() throws {
        let tasks = try store.loadTasks(sourcePath: dir.path, vault: "V", noteFile: "")
        let more = try XCTUnwrap(tasks.first { $0.filePath.hasSuffix("More.md") })
        let tasksFile = try XCTUnwrap(tasks.first { $0.filePath.hasSuffix("Tasks.md") })

        let result = try TaskWriter.toggle(sourcePath: more.filePath, line: more.line, lineNumber: more.lineNumber, done: true)
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent("Inbox/More.md")), Data("- [x] 乙任务\n".utf8))
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent("Tasks.md")), Data("# 今日\n\n- [ ] 甲任务\n".utf8))

        let undone = try TaskWriter.toggle(sourcePath: tasksFile.filePath, line: tasksFile.line, lineNumber: tasksFile.lineNumber, done: true)
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent("Tasks.md")), Data("# 今日\n\n- [x] 甲任务\n".utf8))
        _ = undone
        _ = result
    }

    func testHiddenFoldersAreSkipped() throws {
        let hidden = dir.appendingPathComponent(".obsidian", isDirectory: true)
        try FileManager.default.createDirectory(at: hidden, withIntermediateDirectories: true)
        try Data("- [ ] 不应出现\n".utf8).write(to: hidden.appendingPathComponent("workspace.md"))
        let tasks = try store.loadTasks(sourcePath: dir.path, vault: "V", noteFile: "")
        XCTAssertFalse(tasks.contains { $0.body.contains("不应出现") })
    }
}

private extension String {
    func writeData() -> Data { Data(utf8) }
}
