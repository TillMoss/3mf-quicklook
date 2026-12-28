import SwiftUI

@main
struct ThreeMFQuickLookApp: App {
    var body: some Scene {
        WindowGroup {
            VStack(alignment: .leading, spacing: 14) {
                Text("3MF Quick Look")
                    .font(.largeTitle.bold())
                Text("Le estensioni per il Finder sono installate insieme a questa app.")
                VStack(alignment: .leading, spacing: 8) {
                    Label("Miniature dei file .3mf nelle finestre del Finder", systemImage: "square.grid.2x2")
                    Label("Anteprima 3D ruotabile con la barra spaziatrice", systemImage: "rotate.3d")
                }
                Text("Se le anteprime non compaiono, controlla che le due estensioni siano attive in Impostazioni di Sistema → Generali → Elementi login ed estensioni → Quick Look. L'app può restare chiusa: deve solo rimanere nella cartella Applicazioni.")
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
