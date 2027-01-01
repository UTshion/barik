import SwiftUI

struct MenuBarView: View {
    @ObservedObject var configManager = ConfigManager.shared
    @ObservedObject var displayStore = DisplaySelectionStore.shared
    @ObservedObject var menuBarHeights = MenuBarHeightStore.shared

    /// The display this bar instance is rendered on, used to size the bar to
    /// that screen's system menu bar height. `nil` falls back to the main screen.
    var displayKey: String? = nil

    /// Resolves the current `NSScreen` for `displayKey` live, so resolution
    /// changes are picked up even when the hosting panel is reused.
    private var screen: NSScreen? {
        guard let displayKey else { return NSScreen.main }
        return NSScreen.screens.first { $0.barikDisplayKey == displayKey }
            ?? NSScreen.main
    }

    var body: some View {
        let theme: ColorScheme? =
            switch configManager.config.rootToml.theme {
            case "dark":
                .dark
            case "light":
                .light
            default:
                .none
            }

        let foreground = configManager.config.experimental.foreground
        let barHeight = max(foreground.resolveHeight(for: screen), 1.0)

        widgetRow
            // On short menu bars (e.g. a 30pt external display) widget
            // backgrounds shrink to keep some space above and below.
            .environment(
                \.barikWidgetHeight,
                foreground.widgetHeight(forBarHeight: barHeight))
            .frame(height: barHeight)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, foreground.horizontalPadding)
        // No full-width hit background: the bar floats above the system menu
        // bar, so empty areas must stay fully transparent to let clicks reach
        // native menu bar items. Each widget provides its own hit area.
        .preferredColorScheme(theme)
        .contextMenu { barikContextMenu }
    }

    /// The configured widgets.
    @ViewBuilder
    private var widgetRow: some View {
        let items = configManager.config.rootToml.widgets.displayed

        HStack(spacing: 0) {
            HStack(spacing: configManager.config.experimental.foreground.spacing) {
                ForEach(0..<items.count, id: \.self) { index in
                    let item = items[index]
                    if item.id == "spacer" || item.id == "divider" {
                        // Layout-only items stay click-through.
                        buildView(for: item)
                    } else {
                        buildView(for: item).barikHitArea()
                    }
                }
            }

            if !items.contains(where: { $0.id == "system-banner" }) {
                SystemBannerWidget(withLeftPadding: true)
            }
        }
        .foregroundStyle(Color.foregroundOutside)
    }

    /// Right-click menu on Barik's own bar: display selection plus
    /// restart/quit. Barik covers the native menu bar, so this is the reliable
    /// way to reach these controls.
    @ViewBuilder
    private var barikContextMenu: some View {
        let store = DisplaySelectionStore.shared

        Menu(L("Displays")) {
            Toggle(
                L("All Displays"),
                isOn: Binding(
                    get: { store.mode == .all },
                    set: { if $0 { store.mode = .all } }))
            Toggle(
                L("Main Display Only"),
                isOn: Binding(
                    get: { store.mode == .main },
                    set: { if $0 { store.mode = .main } }))

            Divider()

            ForEach(NSScreen.screens, id: \.barikDisplayKey) { screen in
                Toggle(
                    screen.localizedName,
                    isOn: Binding(
                        get: { store.isTargeted(screen) },
                        set: { _ in store.toggle(screen.barikDisplayKey) }))
            }
        }

        Divider()

        Toggle(
            L("Launch at Login"),
            isOn: Binding(
                get: { LoginItem.isEnabled },
                set: { LoginItem.setEnabled($0) }))

        Divider()

        Button(L("Restart Barik")) { BarikAppControl.restart() }
        Button(L("Quit Barik")) { BarikAppControl.quit() }
    }

    @ViewBuilder
    private func buildView(for item: TomlWidgetItem) -> some View {
        let config = ConfigProvider(
            config: configManager.resolvedWidgetConfig(for: item))

        switch item.id {
        case "default.spaces":
            SpacesWidget().environmentObject(config)

        case "default.network":
            NetworkWidget().environmentObject(config)

        case "default.usage":
            UsageWidget().environmentObject(config)

        case "default.battery":
            BatteryWidget().environmentObject(config)

        case "default.time":
            TimeWidget()
                .environmentObject(config)
            
        case "default.nowplaying":
            NowPlayingWidget()
                .environmentObject(config)

        case "default.audio":
            AudioWidget()
                .environmentObject(config)

        case "default.systemtray":
            SystemTrayWidget()
                .environmentObject(config)

        case "custom.command":
            CustomCommandWidget()
                .environmentObject(config)

        case "spacer":
            Spacer().frame(minWidth: 50, maxWidth: .infinity)

        case "divider":
            Rectangle()
                .fill(Color.active)
                .frame(width: 2, height: 15)
                .clipShape(Capsule())

        case "system-banner":
            SystemBannerWidget()

        default:
            Text("?\(item.id)?").foregroundColor(.red)
        }
    }
}
