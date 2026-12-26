import AppKit
import ApplicationServices
import Observation

/// Tells Vivaldi's profiles apart, so that their windows can get their own icon.
///
/// All profiles run in one process, share one icon and don't appear in window
/// titles. The only per-window hint is the profile button in Vivaldi's toolbar,
/// which is read through the Accessibility API.
@MainActor
@Observable
final class VivaldiProfiles {
    static let shared = VivaldiProfiles()

    /// Profile names by window ID.
    private(set) var profileByWindow: [Int: String] = [:]

    @ObservationIgnored private var isLoading = false
    @ObservationIgnored private var didRequestAccess = false

    private static let bundleId = "com.vivaldi.Vivaldi"
    private static let appName = "Vivaldi"

    private init() {}

    /// Looks up the profile of every Vivaldi window in `spaces`. Returns
    /// whether all of them are known.
    @discardableResult
    func refresh(for spaces: [AnySpace]) async -> Bool {
        let windowIds = Set(
            spaces.flatMap(\.windows).filter { $0.appName == Self.appName }
                .map(\.id))
        guard !windowIds.isEmpty else { return true }
        guard requestAccessIfNeeded(), !isLoading,
            let app = NSRunningApplication.runningApplications(
                withBundleIdentifier: Self.bundleId
            ).first
        else { return false }

        isLoading = true
        defer { isLoading = false }
        let found = await Self.readProfiles(pid: app.processIdentifier)
        guard !Task.isCancelled else { return false }

        // Keep earlier results: a window can be temporarily unreadable, e.g.
        // while its toolbar is hidden.
        let updated = profileByWindow.filter { windowIds.contains($0.key) }
            .merging(found.filter { windowIds.contains($0.key) }) { $1 }
        // Avoid invalidating views when nothing changed.
        if updated != profileByWindow { profileByWindow = updated }
        return windowIds.allSatisfy { profileByWindow[$0] != nil }
    }

    func clear() {
        if !profileByWindow.isEmpty { profileByWindow = [:] }
    }

    private func requestAccessIfNeeded() -> Bool {
        if AXIsProcessTrusted() { return true }
        // Ask at most once per launch.
        guard !didRequestAccess else { return false }
        didRequestAccess = true
        return AXIsProcessTrustedWithOptions(
            ["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    // MARK: - Accessibility

    /// Profile names by window ID. AX calls are synchronous IPC, so this runs
    /// off the main actor with a short timeout.
    @concurrent
    private nonisolated static func readProfiles(pid: pid_t) async -> [Int: String] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        let windows: [AXUIElement] = app.attribute(kAXWindowsAttribute) ?? []

        var profiles: [Int: String] = [:]
        for window in windows {
            var id: CGWindowID = 0
            guard _AXUIElementGetWindow(window, &id) == .success,
                let name = profileName(in: window)
            else { continue }
            profiles[Int(id)] = name
        }
        return profiles
    }

    /// Breadth-first, because the toolbar is much closer to the root than most
    /// of the window's content. It is usually found within 40 elements.
    private nonisolated static func profileName(in window: AXUIElement) -> String? {
        let deadline = ContinuousClock.now + .milliseconds(500)
        var queue = [window]
        var index = 0
        while index < queue.count, index < 400, ContinuousClock.now < deadline {
            let element = queue[index]
            index += 1
            let children: [AXUIElement] =
                element.attribute(kAXChildrenAttribute) ?? []
            let classes: [String] = element.attribute("AXDOMClassList") ?? []
            if classes.contains("profile-popup") {
                return children.lazy.compactMap { button -> String? in
                    button.attribute(kAXTitleAttribute)
                }.first { !$0.isEmpty }
            }
            queue += children
        }
        return nil
    }
}

/// Private but long-standing API, also used by AeroSpace and yabai. There is no
/// public way to get from an accessibility element to its window ID.
@_silgen_name("_AXUIElementGetWindow")
private nonisolated func _AXUIElementGetWindow(
    _ element: AXUIElement, _ id: UnsafeMutablePointer<CGWindowID>
) -> AXError
