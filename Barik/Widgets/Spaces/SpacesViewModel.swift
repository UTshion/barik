import AppKit
import Observation

@MainActor
@Observable
final class SpacesViewModel {
    private(set) var spaces: [AnySpace] = []

    /// Left edge (screen X) of the area occupied by the notch or a notch
    /// overlay app such as BoringNotch. `nil` when there is no notch.
    private(set) var notchLeftBoundary: CGFloat?

    @ObservationIgnored private let provider: (any SpacesProvider)?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var notchTask: Task<Void, Never>?
    @ObservationIgnored private var spaceObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var isLoading = false
    /// A refresh was requested while one was already running.
    @ObservationIgnored private var needsReload = false

    @ObservationIgnored private var eventTask: Task<Void, Never>?
    @ObservationIgnored private var titleTask: Task<Void, Never>?
    @ObservationIgnored private var settleTask: Task<Void, Never>?
    @ObservationIgnored private var tickerToken: UUID?
    /// Whether the window manager is currently reporting changes to us.
    @ObservationIgnored private var isReceivingEvents = false
    @ObservationIgnored private var windowSignature: [WindowSignature]?

    private struct WindowSignature: Equatable {
        let id: Int
        let bounds: CGRect
    }

    /// Focus commands are chained so they run strictly in the order the user
    /// issued them. Otherwise a later `workspace` command could land after
    /// `focus --window-id` and steal focus back from the clicked window.
    @ObservationIgnored private var lastCommand: Task<Void, Never>?
    /// Commands queued but not yet finished. While non-zero, polled results
    /// are dropped so a half-applied swap doesn't flash in the bar.
    @ObservationIgnored private var pendingCommands = 0
    /// Bumped per command; a fetch that started before a command is stale.
    @ObservationIgnored private var commandGeneration = 0

    init() {
        let runningApps = NSWorkspace.shared.runningApplications.compactMap {
            $0.localizedName?.lowercased()
        }
        let config = ConfigManager.shared.config
        if runningApps.contains("yabai") {
            provider = YabaiSpacesProvider(executablePath: config.yabai.path)
        } else if runningApps.contains("aerospace") {
            provider = AerospaceSpacesProvider(
                executablePath: config.aerospace.path)
        } else {
            provider = nil
        }
    }

    // MARK: - Lifecycle

    // Updates are driven by three sources, so that no command has to run while
    // nothing changes:
    // - the window manager's own change events, handled immediately;
    // - changes in the on-screen window list, for what those events don't
    //   cover (windows closed or moved by other means);
    // - a slow full refresh as a safety net.
    // Without change events (yabai, old AeroSpace) the refresh runs every 0.5 s.

    private static let pollIntervalWithoutEvents = Duration.milliseconds(500)
    private static let safetyNetInterval = Duration.seconds(10)
    private static let titleInterval = Duration.seconds(1)
    /// Time after a change by which windows have settled in their new state.
    private static let settleDelay = Duration.milliseconds(400)

    func start() {
        guard pollTask == nil else { return }

        // Refresh immediately on space switches instead of waiting for a tick.
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshAfterChange() }
        }

        startPolling()
        guard let provider else { return }

        // The loops hold `self` weakly so they end once the view model is
        // released, even if `stop()` was never called.
        eventTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let signals = provider.changeSignals() else { return }
                for await _ in signals {
                    guard let self else { return }
                    self.setReceivingEvents(true)
                    self.refreshAfterChange()
                }
                guard let self, !Task.isCancelled else { return }
                let wasConnected = self.isReceivingEvents
                self.setReceivingEvents(false)
                // Reconnect soon after a restart; rarely if never supported.
                try? await Task.sleep(for: .seconds(wasConnected ? 2 : 30))
            }
        }

        notchTask = Task { [weak self] in
            while !Task.isCancelled, let self {
                await self.updateNotchBoundary()
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    func stop() {
        for task in [pollTask, eventTask, titleTask, settleTask, notchTask] {
            task?.cancel()
        }
        pollTask = nil
        eventTask = nil
        titleTask = nil
        settleTask = nil
        notchTask = nil
        if let tickerToken { WindowListTicker.shared.remove(tickerToken) }
        tickerToken = nil
        isReceivingEvents = false
        if let spaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver)
            self.spaceObserver = nil
        }
    }

    private func startPolling() {
        pollTask?.cancel()
        let interval =
            isReceivingEvents
            ? Self.safetyNetInterval : Self.pollIntervalWithoutEvents
        pollTask = Task { [weak self] in
            while !Task.isCancelled, let self {
                self.refresh()
                try? await Task.sleep(for: interval)
            }
        }
    }

    private func setReceivingEvents(_ receiving: Bool) {
        guard receiving != isReceivingEvents else { return }
        isReceivingEvents = receiving
        startPolling()

        titleTask?.cancel()
        titleTask = nil
        if let tickerToken { WindowListTicker.shared.remove(tickerToken) }
        tickerToken = nil
        guard receiving else { return }

        windowSignature = nil
        // Every 0.5 s.
        tickerToken = WindowListTicker.shared.add(everyNthTick: 2) {
            [weak self] windows in
            self?.windowListDidUpdate(windows)
        }
        titleTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.titleInterval)
                guard !Task.isCancelled, let self else { return }
                await self.updateFocusedTitle()
            }
        }
    }

    // MARK: - Loading

    /// Refreshes now, and once more when the change has settled: events can
    /// arrive before the window manager has finished applying them.
    private func refreshAfterChange() {
        refresh()
        settleTask?.cancel()
        settleTask = Task { [weak self] in
            try? await Task.sleep(for: Self.settleDelay)
            guard !Task.isCancelled else { return }
            self?.refresh()
        }
    }

    private func refresh() {
        guard pendingCommands == 0, let provider else { return }
        guard !isLoading else {
            // The running fetch may have missed this change.
            needsReload = true
            return
        }
        isLoading = true
        needsReload = false
        let generation = commandGeneration
        Task {
            defer {
                isLoading = false
                if needsReload { refresh() }
            }
            guard let fetched = await provider.getSpacesWithWindows() else {
                // Don't leave the bar outdated until the safety net runs.
                if isReceivingEvents { retryAfterFailure() }
                return
            }
            guard generation == commandGeneration, pendingCommands == 0
            else { return }
            let sorted = fetched.sorted { lhs, rhs in
                if let l = Int(lhs.id), let r = Int(rhs.id) { return l < r }
                return lhs.id < rhs.id
            }
            // Avoid invalidating views when nothing changed.
            if sorted != spaces { spaces = sorted }
        }
    }

    private func retryAfterFailure() {
        settleTask?.cancel()
        settleTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.refresh()
        }
    }

    /// Refreshes if a normal window appeared, disappeared, moved or changed
    /// its place in the front-to-back order.
    private func windowListDidUpdate(_ windows: WindowListTicker.WindowInfo) {
        let normalLevel = Int(CGWindowLevelForKey(.normalWindow))
        let signature = windows.compactMap { window -> WindowSignature? in
            guard window[kCGWindowLayer as String] as? Int == normalLevel,
                let id = window[kCGWindowNumber as String] as? Int,
                let boundsDict = window[kCGWindowBounds as String] as? NSDictionary,
                let bounds = CGRect(dictionaryRepresentation: boundsDict)
            else { return nil }
            return WindowSignature(id: id, bounds: bounds)
        }
        defer { windowSignature = signature }
        guard let windowSignature, windowSignature != signature else { return }
        refreshAfterChange()
    }

    /// The bar shows a window title only for the focused window, and only if
    /// its space has several windows of the same app. Titles change without any
    /// event, so poll that one title while it is on display.
    private func updateFocusedTitle() async {
        guard let provider, !isLoading, pendingCommands == 0,
            let space = spaces.first(where: { $0.windows.contains(where: \.isFocused) }),
            let window = space.windows.first(where: \.isFocused),
            space.windows.count(where: { $0.appName == window.appName }) > 1
        else { return }
        let generation = commandGeneration
        guard let focused = await provider.getFocusedWindowTitle(),
            generation == commandGeneration, pendingCommands == 0
        else { return }
        guard focused.id == window.id else {
            refresh()
            return
        }
        guard focused.title != window.title else { return }
        spaces = spaces.map { space in
            AnySpace(
                id: space.id, isFocused: space.isFocused,
                windows: space.windows.map {
                    $0.id == focused.id ? $0.withTitle(focused.title) : $0
                })
        }
    }

    // MARK: - Commands

    func switchToSpace(_ space: AnySpace, needWindowFocus: Bool = false) {
        enqueue { provider in
            await provider.focusSpace(
                spaceId: space.id, needWindowFocus: needWindowFocus)
        }
    }

    /// Switches to `space` and then focuses `window`, strictly in that order.
    func switchToWindow(_ window: AnyWindow, in space: AnySpace) {
        enqueue { provider in
            await provider.focusSpace(spaceId: space.id, needWindowFocus: false)
            await provider.focusWindow(windowId: String(window.id))
        }
    }

    /// Swaps the windows of two spaces. The bar updates optimistically so the
    /// drop feels instant; the next refresh reconciles with the real state.
    func swapSpaces(_ first: AnySpace, _ second: AnySpace) {
        guard first.id != second.id else { return }
        let focusedMoves =
            first.windows.contains(where: \.isFocused)
            || second.windows.contains(where: \.isFocused)
        spaces = spaces.map { space in
            switch space.id {
            case first.id:
                AnySpace(
                    id: first.id,
                    isFocused: focusedMoves
                        ? second.windows.contains(where: \.isFocused)
                        : first.isFocused,
                    windows: second.windows)
            case second.id:
                AnySpace(
                    id: second.id,
                    isFocused: focusedMoves
                        ? first.windows.contains(where: \.isFocused)
                        : second.isFocused,
                    windows: first.windows)
            default:
                space
            }
        }
        enqueue { provider in
            await provider.swapSpaces(first, second)
        }
    }

    /// Moves one window from `source` into `target`, updating the bar
    /// optimistically like `swapSpaces`.
    func moveWindow(_ window: AnyWindow, from source: AnySpace, to target: AnySpace) {
        guard source.id != target.id else { return }
        spaces = spaces.compactMap { space in
            switch space.id {
            case source.id:
                let remaining = space.windows.filter { $0.id != window.id }
                // Providers list only spaces with windows; mirror that so an
                // emptied space disappears right away.
                guard !remaining.isEmpty else { return nil }
                return AnySpace(
                    id: space.id, isFocused: space.isFocused, windows: remaining)
            case target.id:
                return AnySpace(
                    id: space.id, isFocused: space.isFocused,
                    windows: space.windows + [window])
            default:
                return space
            }
        }
        enqueue { provider in
            await provider.moveWindow(
                windowId: String(window.id), toSpaceId: target.id)
        }
    }

    private func enqueue(
        _ command: @escaping @Sendable (any SpacesProvider) async -> Void
    ) {
        guard let provider else { return }
        let previous = lastCommand
        pendingCommands += 1
        commandGeneration += 1
        lastCommand = Task {
            await previous?.value
            await command(provider)
            pendingCommands -= 1
            // Reflect the new state right away.
            refresh()
        }
    }

    // MARK: - Notch boundary

    private func updateNotchBoundary() async {
        let boringNotchPID = NSWorkspace.shared.runningApplications.first {
            let name = ($0.localizedName ?? "").lowercased()
            let bundle = ($0.bundleIdentifier ?? "").lowercased()
            return name.contains("boringnotch") || name.contains("boring notch")
                || bundle.contains("boringnotch")
                || bundle.contains("boring-notch")
        }?.processIdentifier

        var boundary: CGFloat?
        if let boringNotchPID {
            boundary = await Self.menuBarWindowMinX(pid: boringNotchPID)
        }
        if boundary == nil,
            let area = NSScreen.main?.auxiliaryTopLeftArea, area.width > 0
        {
            boundary = area.maxX
        }
        if boundary != notchLeftBoundary { notchLeftBoundary = boundary }
    }

    /// Left edge of the given process's widest window sitting in the menu bar
    /// area. Querying the window server is comparatively expensive, so it runs
    /// off the main actor.
    @concurrent
    private nonisolated static func menuBarWindowMinX(pid: pid_t) async
        -> CGFloat?
    {
        guard
            let infoList = CGWindowListCopyWindowInfo(
                [.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]
        else { return nil }

        return infoList.compactMap { info -> CGFloat? in
            guard
                info[kCGWindowOwnerPID as String] as? pid_t == pid,
                let boundsDict = info[kCGWindowBounds as String]
                    as? NSDictionary,
                let bounds = CGRect(dictionaryRepresentation: boundsDict),
                // Quartz coordinates: Y = 0 is the top of the primary screen.
                bounds.minY < 50, bounds.height < 120, bounds.width > 50
            else { return nil }
            return bounds.minX
        }.min()
    }
}
