import XCTest
@testable import GlassIsland

/// The click path the panel uses (PROJECT_CHECK B 表 8→9), end to end through
/// TaskStore: complete a task (exactly one byte written back, the list
/// refreshes, undo is offered), then undo it.
final class TaskStoreToggleTests: XCTestCase {
    private let original = Data("# 收件箱\n\n- [ ] 甲任务\n- [ ] 乙任务\n".utf8)
    private let completed = Data("# 收件箱\n\n- [x] 甲任务\n- [ ] 乙任务\n".utf8)
    private var dir: URL!
    private var note: URL!
    private var config: Config!
    private var store: TaskStore!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("TaskStoreToggleTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        note = dir.appendingPathComponent("Tasks.md")
        try original.write(to: note)
        config = Config()
        config.sourcePath = note.path
        config.vault = "V"
        config.noteFile = "Tasks.md"
        store = TaskStore(configProvider: { [config] in config ?? Config() }, bridge: try MarkdownBridge())
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    /// TaskStore publishes on the main queue: spin it until `condition`.
    private func wait(until condition: @escaping () -> Bool, timeout: TimeInterval = 5) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
            if condition() { return true }
        }
        return condition()
    }

    func testCompleteWritesOneByteRefreshesAndUndoes() throws {
        store.start()
        XCTAssertTrue(wait { self.store.tasks.count == 2 })

        store.toggle(try XCTUnwrap(store.tasks.first { $0.body == "甲任务" }))
        XCTAssertTrue(wait { self.store.undoTask != nil && !self.store.pending })
        XCTAssertEqual(try Data(contentsOf: note), completed, "勾选只翻转一个字节")
        XCTAssertTrue(wait { self.store.tasks.map(\.body) == ["乙任务"] }, "完成后列表只剩未完成任务")
        XCTAssertEqual(store.notice?.text, "已完成一项")

        store.undo()
        XCTAssertTrue(wait { self.store.undoTask == nil && !self.store.pending })
        XCTAssertEqual(try Data(contentsOf: note), original, "撤销后字节级还原")
        XCTAssertTrue(wait { self.store.tasks.map(\.body) == ["甲任务", "乙任务"] })
    }

    func testTogglingAnAlreadyChangedTaskRefusesToWrite() throws {
        store.start()
        XCTAssertTrue(wait { self.store.tasks.count == 2 })
        let first = try XCTUnwrap(store.tasks.first { $0.body == "甲任务" })
        // The note changed underneath the panel (task completed in Obsidian).
        try completed.write(to: note)

        store.toggle(first)
        XCTAssertTrue(wait { self.store.notice?.isError == true && !self.store.pending })
        XCTAssertEqual(try Data(contentsOf: note), completed, "状态不符时不得写入")
        XCTAssertNil(store.undoTask)
    }
}
