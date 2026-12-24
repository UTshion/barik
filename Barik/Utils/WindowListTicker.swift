import AppKit

/// One shared, periodic read of the on-screen window list.
///
/// Several parts of Barik watch windows that macOS posts no notification for.
/// Reading the list is comparatively expensive for both Barik and the
/// WindowServer, so they share a single read per tick instead of each running
/// its own timer.
@MainActor
final class WindowListTicker {
    typealias WindowInfo = [[String: Any]]

    static let shared = WindowListTicker()
    static let interval: TimeInterval = 0.25

    private struct Subscriber {
        let everyNthTick: Int
        let handler: (WindowInfo) -> Void
    }

    private var subscribers: [UUID: Subscriber] = [:]
    private var timer: Timer?
    private var tick = 0

    private init() {}

    /// Calls `handler` with the current window list every `everyNthTick`
    /// ticks until `remove(_:)` is called with the returned token.
    func add(
        everyNthTick: Int = 1, handler: @escaping (WindowInfo) -> Void
    ) -> UUID {
        let id = UUID()
        subscribers[id] = Subscriber(
            everyNthTick: max(1, everyNthTick), handler: handler)
        if timer == nil {
            timer = Timer.scheduledTimer(
                withTimeInterval: Self.interval, repeats: true
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.fire() }
            }
        }
        return id
    }

    func remove(_ id: UUID) {
        subscribers[id] = nil
        guard subscribers.isEmpty else { return }
        timer?.invalidate()
        timer = nil
    }

    private func fire() {
        tick &+= 1
        let due = subscribers.values.filter { tick % $0.everyNthTick == 0 }
        guard !due.isEmpty, let windows = Self.onScreenWindows() else { return }
        due.forEach { $0.handler(windows) }
    }

    /// On-screen windows, front to back. `nil` if the list is unavailable.
    static func onScreenWindows() -> WindowInfo? {
        CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID)
            as? WindowInfo
    }
}
