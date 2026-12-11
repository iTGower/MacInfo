import SwiftUI
import AppKit

enum SupportConfiguration {
    static var url: URL? {
        guard let string = Bundle.main.object(forInfoDictionaryKey: "MacInfoSupportURL") as? String,
              let url = URL(string: string), url.scheme == "https", url.host != nil,
              url.user == nil, url.password == nil else { return nil }
        return url
    }
}

struct AboutView: View {
    @StateObject private var updater = AppUpdateChecker.shared
    private var appIcon: NSImage {
        NSImage(named: "AppIcon") ?? NSApp.applicationIconImage
    }

    var body: some View {
        VStack(spacing: 24) {
            Image(nsImage: appIcon)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: 94, height: 94)
            VStack(spacing: 7) {
                Text("MacInfo").font(.system(size: 28, weight: .semibold))
                Text(L("Версия \(AppInfo.version)")).font(.system(size: 11)).foregroundStyle(.secondary)
            }

            VStack(spacing: 10) {
                Button {
                    updater.checkNow()
                } label: {
                    HStack(spacing: 6) {
                        if case .checking = updater.state {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath")
                        }
                        Text(L("Проверить обновления"))
                    }
                }
                .controlSize(.small)
                .disabled(updater.state == .checking)

                UpdateStatusBanner(updater: updater)
            }
            Text(L("Все данные остаются на Mac")).font(.system(size: 10)).foregroundStyle(.tertiary)
                .padding(.top, 8)
        }
        .padding(35)
        .frame(width: 420)
        .containerBackground(.ultraThinMaterial, for: .window)
        .onAppear {
            DispatchQueue.main.async {
                for window in NSApp.windows where window.identifier?.rawValue == "about" {
                    window.isOpaque = false
                    window.backgroundColor = .clear
                    window.titlebarAppearsTransparent = true
                }
            }
        }
    }
}

struct AboutCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button(L("О MacInfo")) { openWindow(id: "about") }
            Divider()
            Button(L("Проверить обновления…")) {
                openWindow(id: "about")
                AppUpdateChecker.shared.checkNow()
            }
        }
    }
}
