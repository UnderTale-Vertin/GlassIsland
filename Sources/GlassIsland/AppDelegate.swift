import AppKit
import UniformTypeIdentifiers

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var config = Config.load()
    private var bridge: MarkdownBridge?
    private var store: TaskStore?
    private var model: IslandModel?
    private var controller: IslandController?
    private var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        var launchNote = "launch"
        if let exe = Bundle.main.executableURL,
           let attrs = try? FileManager.default.attributesOfItem(atPath: exe.path),
           let built = attrs[.modificationDate] as? Date {
            let formatter = DateFormatter()
            formatter.dateFormat = "MM-dd HH:mm:ss"
            launchNote += " build=\(formatter.string(from: built))"
        }
        DiagLog.log("\(launchNote) mode=\(config.mode)")
        // GLASSISLAND_DIAG=1: dump windows without showing the island; =2:
        // run the normal launch flow first, then dump. Either way exits.
        let diagnosticMode = ProcessInfo.processInfo.environment["GLASSISLAND_DIAG"]
        if diagnosticMode != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                NSLog("DIAG config sourcePath='%@' exists=%d", self.config.sourcePath,
                      FileManager.default.fileExists(atPath: self.config.sourcePath) ? 1 : 0)
                for window in NSApp.windows {
                    NSLog("DIAG class=%@ frame=%@ title='%@' visible=%@ level=%d",
                          window.className,
                          NSStringFromRect(window.frame),
                          window.title,
                          window.isVisible ? "yes" : "no",
                          window.level.rawValue)
                }
                exit(0)
            }
        }
        Res.registerFonts()
        do {
            bridge = try MarkdownBridge()
        } catch {
            presentFatal(message: error.localizedDescription)
            return
        }
        let store = TaskStore(configProvider: { [weak self] in self?.config ?? Config() }, bridge: bridge!)
        self.store = store
        let model = IslandModel(mode: config.mode)
        self.model = model
        let controller = IslandController(model: model, store: store, configProvider: { [weak self] in self?.config ?? Config() })
        self.controller = controller
        model.onMenuAction = { [weak self] action in self?.handleMenuAction(action) }
        model.onTop = config.pinnedOnTop
        store.setOnConfigChanged { [weak self] in
            guard let self else { return }
            self.config = Config.load()
        }
        store.onNeedRealNote = { [weak self] in self?.fallBackToVaultPanel() }
        setupStatusItem()
        // Also started when the configured path is missing right now: the
        // panel then shows why, and the watcher reconnects once it is back.
        store.start()
        // Never auto-prompt: an unconfigured app shows a hint in the panel
        // and in the capsule; picking a note stays user-initiated.
        if diagnosticMode == nil {
            controller.show()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        // The note watcher stops with the process; nothing to persist here.
    }

    // MARK: - Status item

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "checkmark.circle", accessibilityDescription: "GlassIsland")
            button.image?.isTemplate = true
        }
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
    }

    private func rebuildMenu(_ menu: NSMenu) {
        menu.removeAllItems()
        let store = self.store
        let model = self.model

        let refresh = NSMenuItem(title: "立即刷新", action: #selector(menuRefresh(_:)), keyEquivalent: "r")
        refresh.keyEquivalentModifierMask = []
        menu.addItem(refresh)
        let open = NSMenuItem(title: "在 Obsidian 中打开", action: store != nil && config.isConfigured ? #selector(menuOpenNote(_:)) : nil, keyEquivalent: "o")
        open.keyEquivalentModifierMask = []
        menu.addItem(open)
        menu.addItem(.separator())

        let island = NSMenuItem(title: "灵动岛模式", action: model?.mode != .island ? #selector(menuIslandMode(_:)) : nil, keyEquivalent: "")
        island.state = model?.mode == .island ? .on : .off
        menu.addItem(island)
        let floating = NSMenuItem(title: "桌面浮窗模式", action: model?.mode != .floating ? #selector(menuFloatingMode(_:)) : nil, keyEquivalent: "")
        floating.state = model?.mode == .floating ? .on : .off
        menu.addItem(floating)
        if model?.mode == .floating {
            let onTop = NSMenuItem(title: "窗口置顶", action: #selector(menuToggleOnTop(_:)), keyEquivalent: "")
            onTop.state = config.pinnedOnTop ? .on : .off
            menu.addItem(onTop)
        }
        menu.addItem(.separator())

        let pick = NSMenuItem(title: "选择任务笔记…", action: #selector(menuPickNote(_:)), keyEquivalent: ",")
        pick.keyEquivalentModifierMask = [.command]
        menu.addItem(pick)
        let pathItem = NSMenuItem(title: noteSummary(), action: nil, keyEquivalent: "")
        pathItem.isEnabled = false
        menu.addItem(pathItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "退出 GlassIsland", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        _ = store
    }

    private func noteSummary() -> String {
        guard config.isConfigured else { return "未配置任务笔记" }
        return (config.sourcePath as NSString).abbreviatingWithTildeInPath
    }

    // MARK: - Actions

    private func handleMenuAction(_ action: IslandModel.MenuAction) {
        switch action {
        case .toggleOnTop:
            toggleOnTop()
        case .switchMode:
            switchMode()
        case .refresh:
            store?.refresh()
        case .openNote:
            store?.openNote()
        case .pickNote:
            promptForNote(firstRun: false)
        case .pickFolder:
            promptForFolder()
        case .startObsidianPick:
            startObsidianPick()
        case .finishObsidianPick:
            finishObsidianPick()
        case .quit:
            NSApp.terminate(nil)
        }
    }

    /// Adopts the note currently open in Obsidian. Obsidian records it in the
    /// vault's saved layout, so the usual case is one click and no permission
    /// at all; only when nothing can be found does the user get the two-step
    /// flow (activate Obsidian, open the note, then press 完成).
    private func startObsidianPick() {
        if let note = ObsidianSupport.activeNote() {
            model?.showOptions = false
            applyObsidianSource(note, route: "workspace.json")
            return
        }
        guard !ObsidianSupport.vaultEntries(from: ObsidianSupport.registryData() ?? Data()).isEmpty else {
            store?.showNotice(noVaultNotice)
            return
        }
        guard ObsidianSupport.activateObsidian() else {
            store?.showNotice(TaskStore.Notice(
                text: "未检测到 Obsidian，请先安装，或改用「选择任务笔记…」",
                isError: true, autoDismissAfter: 6
            ))
            return
        }
        model?.pickingFromObsidian = true
        model?.showOptions = true
        store?.showNotice(TaskStore.Notice(
            text: "在 Obsidian 中打开目标笔记，等它切过去，再点「完成：采用 Obsidian 当前笔记」",
            isError: false, autoDismissAfter: nil
        ))
    }

    private func finishObsidianPick() {
        model?.pickingFromObsidian = false
        if let note = ObsidianSupport.activeNote() {
            applyObsidianSource(note, route: "workspace.json after activate")
            return
        }
        // Still nothing (layout not saved yet, or no note open): let the user
        // pick inside their vault instead — zero permissions either way.
        fallBackToVaultPanel()
    }

    private func applyObsidianSource(_ note: ObsidianSupport.ActiveNote, route: String) {
        config.sourcePath = (note.vaultPath as NSString).appendingPathComponent(note.file)
        config.vault = note.vaultName
        config.noteFile = note.file
        config.save()
        DiagLog.log("obsidian pick → \(config.sourcePath) vault=\(note.vaultName) (\(route))")
        store?.reloadConfiguration()
        store?.showNotice(TaskStore.Notice(
            text: "任务源已设为 \((note.file as NSString).lastPathComponent)", isError: false, autoDismissAfter: 4
        ))
    }

    private var noVaultNotice: TaskStore.Notice {
        TaskStore.Notice(
            text: "未检测到 Obsidian 笔记库，请先在 Obsidian 中打开一个笔记库，或改用「选择任务笔记…」",
            isError: true, autoDismissAfter: 8
        )
    }

    /// Permission-free fallback: open a picker inside the user's vault.
    private func fallBackToVaultPanel() {
        guard let vault = ObsidianSupport.preferredVault() else {
            store?.showNotice(noVaultNotice)
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: vault.path)
        panel.message = "请在笔记库「\(vault.name)」中选择要显示待办的笔记"
        guard panel.runModal() == .OK, let url = panel.url else {
            DiagLog.log("vault panel pick cancelled")
            return
        }
        config.sourcePath = url.path
        config.vault = vault.name
        config.noteFile = noteFileRelativeToVault(url.path, vaultPath: vault.path)
        config.save()
        DiagLog.log("vault panel pick → \(url.path) vault=\(vault.name)")
        store?.reloadConfiguration()
        store?.showNotice(TaskStore.Notice(text: "任务源已设为 \(url.lastPathComponent)", isError: false, autoDismissAfter: 4))
    }

    /// Folder source: watch every Markdown note inside a directory.
    private func promptForFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = "选择一个文件夹，GlassIsland 将监控其中全部 Markdown 笔记的待办"
        guard panel.runModal() == .OK, let url = panel.url else {
            DiagLog.log("folder pick cancelled")
            return
        }
        config.sourcePath = url.path
        // Wikilinks and "open in Obsidian" only work with a vault Obsidian
        // knows: the registered vault containing the folder, else the folder
        // itself — never whatever vault the previous source happened to use.
        if let vault = ObsidianSupport.vault(containing: url.path, vaults: ObsidianSupport.vaultPaths()) {
            config.vault = vault.name
        } else {
            config.vault = url.lastPathComponent
        }
        config.noteFile = url.lastPathComponent
        config.save()
        DiagLog.log("folder pick → \(url.path) vault=\(config.vault)")
        store?.reloadConfiguration()
        store?.showNotice(TaskStore.Notice(text: "已监控文件夹 \(url.lastPathComponent)", isError: false, autoDismissAfter: 4))
    }

    private func noteFileRelativeToVault(_ path: String, vaultPath: String) -> String {
        let note = (path as NSString).standardizingPath
        let root = (vaultPath as NSString).standardizingPath
        guard note.hasPrefix(root + "/") else { return (note as NSString).lastPathComponent }
        return String(note.dropFirst(root.count + 1))
    }

    @objc private func menuRefresh(_ sender: NSMenuItem) { store?.refresh() }
    @objc private func menuOpenNote(_ sender: NSMenuItem) { store?.openNote() }
    @objc private func menuIslandMode(_ sender: NSMenuItem) {
        if model?.mode != .island { switchMode() }
    }
    @objc private func menuFloatingMode(_ sender: NSMenuItem) {
        if model?.mode != .floating { switchMode() }
    }
    @objc private func menuToggleOnTop(_ sender: NSMenuItem) { toggleOnTop() }
    @objc private func menuPickNote(_ sender: NSMenuItem) { promptForNote(firstRun: false) }

    private func toggleOnTop() {
        config.pinnedOnTop.toggle()
        model?.onTop = config.pinnedOnTop
        config.save()
        controller?.refitForLevelChange()
    }

    private func switchMode() {
        guard let model else { return }
        let newMode: IslandMode = model.mode == .island ? .floating : .island
        model.setMode(newMode)
        config.mode = newMode
        config.save()
        controller?.applyModeChange(newMode)
    }

    // MARK: - Note picking

    private func promptForNote(firstRun: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.init(filenameExtension: "md") ?? .text, .init(filenameExtension: "markdown") ?? .text, .plainText]
        panel.message = "选择一篇包含 - [ ] 待办的 Markdown 笔记（只用这一篇，不会改动其他笔记）"
        // Start inside the user's own vault when there is one.
        if let vault = ObsidianSupport.preferredVault() {
            panel.directoryURL = URL(fileURLWithPath: vault.path)
        }
        guard panel.runModal() == .OK, let url = panel.url else {
            DiagLog.log("note pick cancelled")
            return
        }
        configureNote(url: url)
    }

    private func configureNote(url: URL) {
        // Inside a registered vault nothing needs asking: the vault and the
        // note's path relative to it are known. The dialog is only for
        // standalone notes outside every vault.
        if let vault = ObsidianSupport.vault(containing: url.path, vaults: ObsidianSupport.vaultPaths()) {
            config.sourcePath = url.path
            config.vault = vault.name
            config.noteFile = noteFileRelativeToVault(url.path, vaultPath: vault.path)
            config.save()
            DiagLog.log("note pick → \(url.path) vault=\(vault.name) (registry)")
            store?.reloadConfiguration()
            store?.showNotice(TaskStore.Notice(text: "任务源已设为 \(url.lastPathComponent)", isError: false, autoDismissAfter: 4))
            return
        }
        let alert = NSAlert()
        alert.messageText = "配置任务笔记"
        alert.informativeText = "笔记：\(url.path)\n\n笔记库名（vault）用于生成 Obsidian 跳转链接；笔记路径是相对笔记库的路径。"
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")

        let vaultField = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        vaultField.placeholderString = "vault 名称"
        vaultField.stringValue = url.deletingLastPathComponent().lastPathComponent
        let vaultLabel = NSTextField(labelWithString: "vault 名称：")

        let noteField = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        noteField.placeholderString = "笔记库内路径，如 Inbox/Tasks.md"
        noteField.stringValue = url.lastPathComponent
        let noteLabel = NSTextField(labelWithString: "笔记库内路径：")

        let stack = NSStackView(views: [vaultLabel, vaultField, noteLabel, noteField])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.widthAnchor.constraint(equalToConstant: 300).isActive = true
        alert.accessoryView = stack

        guard alert.runModal() == .alertFirstButtonReturn else {
            DiagLog.log("note pick → \(url.path) dialog cancelled")
            return
        }
        config.sourcePath = url.path
        config.vault = vaultField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        config.noteFile = noteField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if config.noteFile.isEmpty { config.noteFile = url.lastPathComponent }
        if config.vault.isEmpty { config.vault = url.deletingLastPathComponent().lastPathComponent }
        config.save()
        DiagLog.log("note pick → \(url.path) vault=\(config.vault) (manual)")
        store?.reloadConfiguration()
        store?.showNotice(TaskStore.Notice(text: "任务源已设为 \(url.lastPathComponent)", isError: false, autoDismissAfter: 4))
    }

    private func presentFatal(message: String) {
        let alert = NSAlert()
        alert.messageText = "GlassIsland"
        alert.informativeText = message
        alert.runModal()
    }
}

extension AppDelegate: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        rebuildMenu(menu)
    }
}
