import AppKit
import ApplicationServices
import Observation
import SwiftUI

/// Tells Vivaldi's profiles apart, so that their windows can get a badge.
///
/// All profiles run in one process, share one icon and don't appear in window
/// titles. The only per-window hint is the profile button in Vivaldi's toolbar,
/// which is read through the Accessibility API.
@MainActor
@Observable
final class VivaldiProfiles {
    static let shared = VivaldiProfiles()

    struct Badge: Equatable {
        let label: String
        let color: Color
    }

    private(set) var badges: [Int: Badge] = [:]

    @ObservationIgnored private var profileByWindow: [Int: String] = [:]
    @ObservationIgnored private var isLoading = false
    @ObservationIgnored private var didRequestAccess = false

    private static let bundleId = "com.vivaldi.Vivaldi"
    private static let appName = "Vivaldi"
    private static let knownProfilesKey = "vivaldiKnownProfiles"
    private static let colors: [Color] = [
        .blue, .orange, .green, .pink, .purple, .teal,
    ]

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
        profileByWindow = profileByWindow.filter { windowIds.contains($0.key) }
            .merging(found.filter { windowIds.contains($0.key) }) { $1 }
        updateBadges()
        return windowIds.allSatisfy { profileByWindow[$0] != nil }
    }

    func clear() {
        profileByWindow = [:]
        if !badges.isEmpty { badges = [:] }
    }

    private func requestAccessIfNeeded() -> Bool {
        if AXIsProcessTrusted() { return true }
        // Ask at most once per launch.
        guard !didRequestAccess else { return false }
        didRequestAccess = true
        return AXIsProcessTrustedWithOptions(
            ["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    private func updateBadges() {
        // Remembered in the order they were first seen, so that a profile keeps
        // its color no matter which other profiles are open.
        let defaults = UserDefaults.standard
        var known = defaults.stringArray(forKey: Self.knownProfilesKey) ?? []
        let new = Set(profileByWindow.values).subtracting(known).sorted()
        if !new.isEmpty {
            known += new
            defaults.set(known, forKey: Self.knownProfilesKey)
        }

        var updated: [Int: Badge] = [:]
        // With a single profile there is nothing to tell apart.
        if known.count > 1 {
            for (window, profile) in profileByWindow {
                guard let index = known.firstIndex(of: profile) else { continue }
                updated[window] = Badge(
                    label: Self.label(for: profile, among: known),
                    color: Self.colors[index % Self.colors.count])
            }
        }
        if updated != badges { badges = updated }
    }

    /// The first letter in which the profile names differ ("Shion" and
    /// "ShionWork" become "S" and "W").
    private static func label(for profile: String, among known: [String]) -> String {
        let prefix = known.dropFirst().reduce(known.first ?? "") {
            $0.commonPrefix(with: $1)
        }
        let rest = profile.dropFirst(prefix.count)
            .first { $0.isLetter || $0.isNumber }
        return (rest ?? profile.first).map { String($0).uppercased() } ?? ""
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

/// Overlays the profile badge on a window's icon, if it has one.
struct ProfileBadgeModifier: ViewModifier {
    let windowId: Int
    let iconSize: CGFloat

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottomTrailing) {
            if let badge = VivaldiProfiles.shared.badges[windowId] {
                let size = iconSize * 0.55
                Text(badge.label)
                    .font(.system(size: size * 0.8, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(width: size, height: size)
                    .background(badge.color, in: Circle())
                    .overlay(Circle().strokeBorder(.white.opacity(0.8), lineWidth: 0.5))
                    .offset(x: 1, y: 1)
            }
        }
    }
}
