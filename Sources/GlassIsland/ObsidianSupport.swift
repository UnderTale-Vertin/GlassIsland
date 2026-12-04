import AppKit

/// Resolves the user's Obsidian context from files Obsidian keeps on disk:
/// its vault registry (obsidian.json) and each vault's saved layout
/// (<vault>/.obsidian/workspace.json). No Automation or Accessibility
/// permission is involved — the earlier window-title route needed Apple
/// events to System Events and failed with -1743 on every attempt.
enum ObsidianSupport {
    struct VaultEntry {
        let name: String
        let path: String
        let isOpen: Bool
        let ts: Double
    }

    /// The note open in Obsidian's editor.
    struct ActiveNote: Equatable {
        /// Vault-relative path, e.g. "Inbox/任务收件箱.md".
        let file: String
        let vaultName: String
        let vaultPath: String
    }

    // MARK: - Vault registry

    private static var registryURL: URL {
        FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("obsidian/obsidian.json")
    }

    static func registryData() -> Data? {
        try? Data(contentsOf: registryURL)
    }

    /// name → path, from Obsidian's own vault registry.
    static func vaultPaths() -> [String: String] {
        vaultPaths(from: registryData() ?? Data())
    }

    static func vaultPaths(from data: Data) -> [String: String] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let vaults = obj["vaults"] as? [String: Any] else { return [:] }
        var result: [String: String] = [:]
        for (_, entry) in vaults {
            guard let entry = entry as? [String: Any],
                  let path = entry["path"] as? String else { continue }
            let name = (path as NSString).lastPathComponent
            result[name] = path
        }
        return result
    }

    static func vaultEntries(from data: Data) -> [VaultEntry] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let vaults = obj["vaults"] as? [String: Any] else { return [] }
        var result: [VaultEntry] = []
        for (_, entry) in vaults {
            guard let entry = entry as? [String: Any],
                  let path = entry["path"] as? String else { continue }
            result.append(VaultEntry(
                name: (path as NSString).lastPathComponent,
                path: path,
                isOpen: (entry["open"] as? Bool) ?? false,
                ts: (entry["ts"] as? Double) ?? 0
            ))
        }
        return result
    }

    /// The vault Obsidian last had open (its own "open" flag, else newest).
    static func preferredVault() -> VaultEntry? {
        guard let data = registryData() else { return nil }
        let entries = vaultEntries(from: data)
        return entries.first { $0.isOpen } ?? entries.max { $0.ts < $1.ts }
    }

    static func vaultPath(named name: String) -> String? {
        vaultPaths()[name]
    }

    /// The registered vault that contains an absolute path (deepest root wins),
    /// so a note or folder picked from disk lands in the right vault.
    static func vault(containing path: String, vaults: [String: String]) -> (name: String, path: String)? {
        let target = normalize(path)
        var best: (name: String, path: String)?
        for (name, root) in vaults {
            let root = normalize(root)
            guard target == root || target.hasPrefix(root + "/") else { continue }
            if best == nil || root.count > best!.path.count {
                best = (name, root)
            }
        }
        return best
    }

    private static func normalize(_ path: String) -> String {
        var result = (path as NSString).standardizingPath
        while result.count > 1 && result.hasSuffix("/") { result.removeLast() }
        return result
    }

    // MARK: - Active note

    /// The note open in Obsidian's editor, read with zero permissions.
    static func activeNote() -> ActiveNote? {
        guard let registry = registryData() else { return nil }
        return activeNote(registryData: registry) { vaultPath in
            try? Data(contentsOf: URL(fileURLWithPath: vaultPath, isDirectory: true)
                .appendingPathComponent(".obsidian/workspace.json"))
        }
    }

    /// Pure form: `workspaceData` hands back a vault's saved layout.
    static func activeNote(registryData: Data, workspaceData: (String) -> Data?) -> ActiveNote? {
        let entries = vaultEntries(from: registryData)
        // Vaults Obsidian has open come first (newest wins), then the rest.
        let ordered = entries.filter { $0.isOpen }.sorted { $0.ts > $1.ts }
            + entries.filter { !$0.isOpen }.sorted { $0.ts > $1.ts }
        for vault in ordered {
            guard let data = workspaceData(vault.path),
                  let file = activeFile(fromWorkspace: data),
                  FileManager.default.fileExists(atPath: (vault.path as NSString).appendingPathComponent(file)) else {
                continue
            }
            return ActiveNote(file: file, vaultName: vault.name, vaultPath: vault.path)
        }
        return nil
    }

    /// Obsidian saves its layout with `active` = the leaf the user was in.
    /// Falls back to the newest Markdown entry of `lastOpenFiles`.
    static func activeFile(fromWorkspace data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let active = obj["active"] as? String,
           let leaf = leaf(id: active, in: obj["main"]),
           let state = leaf["state"] as? [String: Any],
           state["type"] as? String == "markdown",
           let file = (state["state"] as? [String: Any])?["file"] as? String,
           isMarkdown(file) {
            return file
        }
        return (obj["lastOpenFiles"] as? [Any])?
            .compactMap { $0 as? String }
            .first { isMarkdown($0) }
    }

    private static func leaf(id: String, in node: Any?) -> [String: Any]? {
        guard let dictionary = node as? [String: Any] else {
            for child in (node as? [Any]) ?? [] {
                if let found = leaf(id: id, in: child) { return found }
            }
            return nil
        }
        if dictionary["id"] as? String == id { return dictionary }
        return leaf(id: id, in: dictionary["children"])
    }

    private static func isMarkdown(_ file: String) -> Bool {
        let ext = (file as NSString).pathExtension.lowercased()
        return ext == "md" || ext == "markdown"
    }

    // MARK: - Activation

    @discardableResult
    static func activateObsidian() -> Bool {
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: "md.obsidian").first {
            app.activate()
            DiagLog.log("activateObsidian running=\(app.isActive ? "activated" : "ignored")")
            if app.isActive { return true }
        } else {
            DiagLog.log("activateObsidian not running")
        }
        // activate() from a non-active accessory app is often ignored;
        // re-opening through the workspace reliably brings Obsidian forward.
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "md.obsidian") else {
            DiagLog.log("activateObsidian FAILED: Obsidian not installed")
            return false
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        DiagLog.log("activateObsidian via openApplication")
        return true
    }
}
