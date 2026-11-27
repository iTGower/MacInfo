import SwiftUI
import AppKit
//import MacSenseCore

enum SupportConfiguration {
    static var url: URL? {
        guard let string = Bundle.main.object(forInfoDictionaryKey: "MacSenseSupportURL") as? String,
              let url = URL(string: string), url.scheme == "https", url.host != nil,
              url.user == nil, url.password == nil else { return nil }
        return url
    }
}

struct AboutView: View {
    private var appIcon: NSImage {
        NSImage(named: "AppIcon") ?? NSApp.applicationIconImage
    }

    var body: some View {
        VStack(spacing: 20) {
            Image(nsImage: appIcon)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: 94, height: 94)
            VStack(spacing: 7) {
                Text("MacSense").font(.system(size: 28, weight: .semibold))
                Text(L("Версия \(AppInfo.version)")).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Divider()
            Text(L("Все данные остаются на Mac")).font(.system(size: 10)).foregroundStyle(.tertiary)
        }.padding(35).frame(width: 420).background(Palette.background)
    }
}

struct AboutCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button(L("О MacSense")) { openWindow(id: "about") }
        }
    }
}
