import SwiftUI

@main
struct ThreeMFQuickLookApp: App {
    var body: some Scene {
        WindowGroup {
            VStack(alignment: .leading, spacing: 14) {
                Text("3MF Quick Look")
                    .font(.largeTitle.bold())
                Text("The Finder extensions are installed together with this app.")
                VStack(alignment: .leading, spacing: 8) {
                    Label("Thumbnails for .3mf files in Finder windows", systemImage: "square.grid.2x2")
                    Label("Interactive 3D preview with the space bar", systemImage: "rotate.3d")
                }
                Text("If previews do not appear, check that both extensions are enabled in System Settings → General → Login Items & Extensions → Quick Look. The app does not need to stay open: it only has to remain in the Applications folder.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(28)
            .frame(width: 520)
        }
        .windowResizability(.contentSize)
    }
}
