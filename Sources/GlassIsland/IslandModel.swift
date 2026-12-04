import Foundation
import Combine

/// Window/UI phase state. Nothing is visible by default: an invisible
/// hotspot strip along the top edge of the screen reveals the pill, hover
/// expands it, and moving away hides it completely.
final class IslandModel: ObservableObject {
    enum MenuAction {
        case toggleOnTop
        case switchMode
        case refresh
        case openNote
        case pickNote
        case pickFolder
        case startObsidianPick
        case finishObsidianPick
        case quit
    }

    @Published var visible = false
    @Published var expanded = false
    @Published var pinned = false
    @Published var mode: IslandMode
    /// Inline options section (replaces popup menus, which cannot open in a
    /// non-activating panel).
    @Published var showOptions = false
    /// "从 Obsidian 选择当前笔记" flow in progress.
    @Published var pickingFromObsidian = false
    /// Window-pinning state for floating mode (kept in Config, mirrored here).
    @Published var onTop = false
    /// Highlighted row (hover) for the circle tint.
    @Published var hoveredLine: String?
    /// Panel content height reported by the AppKit content view; drives refit.
    @Published var contentHeight: CGFloat = 320

    var onMenuAction: (MenuAction) -> Void = { _ in }

    /// How long the capsule waits for the cursor after it leaves the top-edge
    /// strip (see hotspotExited). Tests shorten it.
    static var stripExitGrace: TimeInterval = 1.5

    private var hideWork: DispatchWorkItem?

    init(mode: IslandMode) {
        self.mode = mode
        if mode == .floating {
            visible = true
            expanded = true
        }
    }

    /// Mouse touched the invisible strip at the very top edge of the screen.
    func hotspotEntered() {
        guard mode == .island else { return }
        hideWork?.cancel()
        hideWork = nil
        visible = true
    }

    /// Mouse left the strip without the island having expanded (or being
    /// pinned). Pushing on into the notch instead of touching the capsule used
    /// to leave the capsule at the top edge until the next hover; it now goes
    /// away once the cursor has had a moment to come back down onto it.
    func hotspotExited() {
        guard mode == .island, !expanded, !pinned else { return }
        scheduleHide(after: Self.stripExitGrace)
    }

    func setHovering(_ hovering: Bool) {
        if hovering {
            hideWork?.cancel()
            hideWork = nil
            if mode == .island {
                visible = true
                expanded = true
            }
        } else {
            guard mode == .island, !pinned else { return }
            scheduleHide(after: 0.32)
        }
    }

    /// "…" button or right-click: open the inline options section.
    func optionsToggled() {
        if showOptions {
            showOptions = false
            return
        }
        hideWork?.cancel()
        hideWork = nil
        visible = true
        expanded = true
        showOptions = true
    }

    /// Click on the panel — anywhere except its controls (see
    /// PanelContentView.hitTest), the collapsed capsule included: the first
    /// click pins and expands it, the next click hides everything. Floating
    /// mode ignores it.
    func panelClicked() {
        guard mode == .island else { return }
        hideWork?.cancel()
        hideWork = nil
        if pinned {
            dismiss()
        } else {
            pinned = true
            visible = true
            expanded = true
            showOptions = false
        }
    }

    /// Esc or outside click: hide everything.
    func dismiss() {
        pinned = false
        showOptions = false
        hideWork?.cancel()
        hideWork = nil
        if mode == .island {
            expanded = false
            visible = false
        }
    }

    func setMode(_ newMode: IslandMode) {
        guard newMode != mode else { return }
        mode = newMode
        hideWork?.cancel()
        hideWork = nil
        pinned = false
        showOptions = false
        visible = (newMode == .floating)
        expanded = (newMode == .floating)
    }

    private func scheduleHide(after delay: TimeInterval) {
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.pinned else { return }
            self.expanded = false
            self.visible = false
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        hideWork = work
    }
}
