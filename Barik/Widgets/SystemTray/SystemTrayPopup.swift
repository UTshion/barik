import SwiftUI

/// Popup window showing all system tray applications.
struct SystemTrayPopup: View {
    let viewModel: SystemTrayViewModel
    
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Image(systemName: "menubar.rectangle")
                    .foregroundColor(.white)
                Text(L("System tray"))
                    .foregroundColor(.white)
                    .font(.headline)
            }
            
            if viewModel.trayItems.isEmpty {
                Text(L("No apps to show"))
                    .foregroundColor(.white.opacity(0.6))
                    .font(.subheadline)
                    .padding(.vertical, 20)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(viewModel.trayItems) { item in
                            Button(action: {
                                viewModel.press(item)
                            }) {
                                HStack(spacing: 12) {
                                    Image(nsImage: viewModel.icon(for: item) ?? NSImage())
                                        .resizable()
                                        .scaledToFit()
                                        .frame(width: 24, height: 24)
                                    
                                    Text(item.name)
                                        .foregroundColor(.white)
                                        .font(.subheadline)
                                    
                                    Spacer()
                                }
                                .padding(.vertical, 8)
                                .padding(.horizontal, 12)
                                .background(Color.white.opacity(0.1))
                                .cornerRadius(8)
                            }
                            .buttonStyle(PlainButtonStyle())
                        }
                    }
                }
            }
        }
        .padding(25)
        .background(Color.black)
        .frame(width: 300)
        .frame(maxHeight: 400)
    }
}

struct SystemTrayPopup_Previews: PreviewProvider {
    static var previews: some View {
        SystemTrayPopup(viewModel: SystemTrayViewModel())
            .previewLayout(.sizeThatFits)
    }
}
