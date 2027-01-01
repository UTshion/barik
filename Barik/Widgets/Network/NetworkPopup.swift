import SwiftUI

/// Window displaying detailed network status information.
struct NetworkPopup: View {
    private let viewModel = NetworkStatusViewModel.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if viewModel.wifiState != .notSupported {
                HStack(spacing: 8) {
                    wifiIcon
                    Text(networkName)
                        .foregroundColor(.white)
                        .font(.headline)
                }

                if viewModel.ssid != "Not connected"
                    && viewModel.ssid != "No interface"
                {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(
                            L("Signal strength: \(viewModel.wifiSignalStrength.label)")
                        )
                        Text(L("RSSI: \(viewModel.rssi)"))
                        Text(L("Noise: \(viewModel.noise)"))
                        Text(L("Channel: \(viewModel.channel)"))
                    }
                    .font(.subheadline)
                }
            }

            // Ethernet section
            if viewModel.ethernetState != .notSupported {
                HStack(spacing: 8) {
                    ethernetIcon
                    Text(L("Ethernet: \(viewModel.ethernetState.label)"))
                        .foregroundColor(.white)
                        .font(.headline)
                }
            }
        }
        .padding(25)
        .background(Color.black)
    }

    /// The name of the network, or why there is none.
    private var networkName: String {
        switch viewModel.ssid {
        case "Not connected": L("Not connected")
        case "No interface": L("No interface")
        default: viewModel.ssid
        }
    }

    /// Chooses the Wi‑Fi icon based on the status and connection availability.
    private var wifiIcon: some View {
        if viewModel.ssid == "Not connected" {
            return Image(systemName: "wifi.slash")
                .padding(8)
                .background(Color.red.opacity(0.8))
                .clipShape(Circle())
                .foregroundStyle(.white)
        }
        switch viewModel.wifiState {
        case .connected:
            return Image(systemName: "wifi")
                .padding(8)
                .background(Color.blue.opacity(0.8))
                .clipShape(Circle())
                .foregroundStyle(.white)
        case .connecting:
            return Image(systemName: "wifi")
                .padding(8)
                .background(Color.yellow.opacity(0.8))
                .clipShape(Circle())
                .foregroundStyle(.white)
        case .connectedWithoutInternet:
            return Image(systemName: "wifi.exclamationmark")
                .padding(8)
                .background(Color.yellow.opacity(0.8))
                .clipShape(Circle())
                .foregroundStyle(.white)
        case .disconnected:
            return Image(systemName: "wifi.slash")
                .padding(8)
                .background(Color.gray.opacity(0.8))
                .clipShape(Circle())
                .foregroundStyle(.white)
        case .disabled:
            return Image(systemName: "wifi.slash")
                .padding(8)
                .background(Color.red.opacity(0.8))
                .clipShape(Circle())
                .foregroundStyle(.white)
        case .notSupported:
            return Image(systemName: "wifi.exclamationmark")
                .padding(8)
                .background(Color.gray.opacity(0.8))
                .clipShape(Circle())
                .foregroundStyle(.white)
        }
    }

    private var ethernetIcon: some View {
        switch viewModel.ethernetState {
        case .connected:
            return Image(systemName: "network")
                .padding(8)
                .background(Color.blue.opacity(0.8))
                .clipShape(Circle())
        case .connectedWithoutInternet:
            return Image(systemName: "network")
                .padding(8)
                .background(Color.yellow.opacity(0.8))
                .clipShape(Circle())
        case .connecting:
            return Image(systemName: "network.slash")
                .padding(8)
                .background(Color.yellow.opacity(0.8))
                .clipShape(Circle())
        case .disconnected:
            return Image(systemName: "network.slash")
                .padding(8)
                .background(Color.gray.opacity(0.8))
                .clipShape(Circle())
        case .disabled:
            return Image(systemName: "network.slash")
                .padding(8)
                .background(Color.red.opacity(0.8))
                .clipShape(Circle())
        case .notSupported:
            return Image(systemName: "questionmark.circle")
                .padding(8)
                .background(Color.gray.opacity(0.8))
                .clipShape(Circle())
        }
    }
}

extension NetworkState {
    fileprivate var label: String {
        switch self {
        case .connected: L("Connected")
        case .connectedWithoutInternet: L("No Internet")
        case .connecting: L("Connecting")
        case .disconnected: L("Disconnected")
        case .disabled: L("Disabled")
        case .notSupported: L("Not Supported")
        }
    }
}

extension WifiSignalStrength {
    fileprivate var label: String {
        switch self {
        case .low: L("Low")
        case .medium: L("Medium")
        case .high: L("High")
        case .unknown: L("Unknown")
        }
    }
}

struct NetworkPopup_Previews: PreviewProvider {
    static var previews: some View {
        NetworkPopup()
            .previewLayout(.sizeThatFits)
    }
}
