import Foundation
import os

nonisolated final class AerospaceSpacesProvider: SpacesProvider {
    private let executablePath: String
    private static let timeout: TimeInterval = 3.0
    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "app.barik",
        category: "AerospaceProvider")

    init(executablePath: String) {
        self.executablePath = executablePath
    }

    /// Set once this AeroSpace turned out not to know `workspace-is-focused`.
    private let needsLegacyQuery = OSAllocatedUnfairLock(initialState: false)

    @concurrent func getSpacesWithWindows() async -> [AnySpace]? {
        if needsLegacyQuery.withLock({ $0 }) { return await querySpacesLegacy() }
        if let spaces = await querySpaces() { return spaces }
        guard let spaces = await querySpacesLegacy() else { return nil }
        // Only conclude that the format is unsupported if AeroSpace itself
        // answers; otherwise it was just not running.
        if await run(["list-windows", "--all", "--format", "%{workspace-is-focused}"])
            == nil
        {
            needsLegacyQuery.withLock { $0 = true }
        }
        return spaces
    }

    /// Everything the bar shows in two queries. Spaces without windows aren't
    /// displayed, so the window list alone is enough to build them.
    private func querySpaces() async -> [AnySpace]? {
        async let windowsTask: [AeroWindow]? = decode([
            "list-windows", "--all", "--json", "--format",
            "%{window-id} %{app-name} %{window-title} %{workspace} %{workspace-is-focused}",
        ])
        async let focusedWindowTask: [AeroWindow]? = decode(
            ["list-windows", "--focused", "--json"])

        guard let windows = await windowsTask else { return nil }
        let focusedWindow = await focusedWindowTask?.first

        var spaceDict: [String: AeroSpace] = [:]
        for var window in windows {
            // Windows without a workspace need the focused one looked up.
            guard let key = window.workspace, !key.isEmpty,
                let spaceIsFocused = window.workspaceIsFocused
            else { return nil }
            window.isFocused = window.id == focusedWindow?.id
            spaceDict[
                key, default: AeroSpace(workspace: key, isFocused: spaceIsFocused)
            ].windows.append(window)
        }
        return spaceDict.values.map { space in
            var space = space
            space.windows.sort { $0.id < $1.id }
            return AnySpace(space)
        }
    }

    func changeSignals() -> AsyncStream<Void>? {
        // The initial state AeroSpace sends doubles as proof of connection.
        // Versions without `subscribe` exit with an error, ending the stream.
        SubprocessRunner.outputSignals(
            executable: executablePath,
            arguments: [
                "subscribe", "focus-changed", "focused-monitor-changed",
                "focused-workspace-changed", "window-detected",
                "binding-triggered",
            ])
    }

    @concurrent func getFocusedWindowTitle() async -> (id: Int, title: String)? {
        let windows: [AeroWindow]? = await decode(
            ["list-windows", "--focused", "--json"])
        return windows?.first.map { ($0.id, $0.title) }
    }

    private func querySpacesLegacy() async -> [AnySpace]? {
        // The four queries are independent; run them concurrently so one
        // refresh costs roughly a single CLI round-trip.
        async let spacesTask: [AeroSpace]? = decode(
            ["list-workspaces", "--all", "--json"])
        async let windowsTask: [AeroWindow]? = decode([
            "list-windows", "--all", "--json", "--format",
            "%{window-id} %{app-name} %{window-title} %{workspace}",
        ])
        async let focusedSpaceTask: [AeroSpace]? = decode(
            ["list-workspaces", "--focused", "--json"])
        async let focusedWindowTask: [AeroWindow]? = decode(
            ["list-windows", "--focused", "--json"])

        guard var spaces = await spacesTask, let windows = await windowsTask
        else { return nil }
        let focusedSpace = await focusedSpaceTask?.first
        let focusedWindow = await focusedWindowTask?.first

        if let focusedSpace {
            for i in spaces.indices {
                spaces[i].isFocused = spaces[i].id == focusedSpace.id
            }
        }

        var spaceDict = Dictionary(
            spaces.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for var window in windows {
            window.isFocused = window.id == focusedWindow?.id
            // Windows without a workspace belong to the focused one.
            let key =
                (window.workspace?.isEmpty == false
                    ? window.workspace : focusedSpace?.id) ?? ""
            spaceDict[key]?.windows.append(window)
        }

        return spaceDict.values
            .filter { !$0.windows.isEmpty }
            .map { space in
                var space = space
                space.windows.sort { $0.id < $1.id }
                return AnySpace(space)
            }
    }

    @concurrent func focusSpace(spaceId: String, needWindowFocus: Bool) async {
        _ = await run(["workspace", spaceId])
    }

    @concurrent func focusWindow(windowId: String) async {
        // `focus --window-id` also switches to the window's workspace.
        _ = await run(["focus", "--window-id", windowId])
    }

    @concurrent func swapSpaces(_ first: AnySpace, _ second: AnySpace) async {
        // Snapshot both window lists before moving anything, otherwise the
        // second pass would move the first space's windows straight back.
        for window in first.windows {
            _ = await run([
                "move-node-to-workspace", "--window-id", String(window.id),
                second.id,
            ])
        }
        for window in second.windows {
            _ = await run([
                "move-node-to-workspace", "--window-id", String(window.id),
                first.id,
            ])
        }
        // Keep focus on the window the user was working in, wherever it went.
        if let focused = (first.windows + second.windows).first(where: \.isFocused) {
            _ = await run(["focus", "--window-id", String(focused.id)])
        }
    }

    @concurrent func moveWindow(windowId: String, toSpaceId: String) async {
        _ = await run(["move-node-to-workspace", "--window-id", windowId, toSpaceId])
    }

    private func run(_ arguments: [String]) async -> Data? {
        guard
            let result = await SubprocessRunner.run(
                executable: executablePath, arguments: arguments,
                timeout: Self.timeout),
            !result.timedOut, result.exitCode == 0
        else { return nil }
        return result.stdout
    }

    private func decode<T: Decodable>(_ arguments: [String]) async -> T? {
        // Empty output means "nothing matched" (e.g. no focused window).
        guard let data = await run(arguments), !data.isEmpty else { return nil }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            Self.logger.error(
                "Decode error for \(arguments.joined(separator: " "), privacy: .public): \(error.localizedDescription, privacy: .public)"
            )
            return nil
        }
    }
}
