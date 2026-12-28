import Cocoa
import Quartz
import SceneKit

final class PreviewViewController: NSViewController, QLPreviewingController {
    private let sceneView = SCNView()
    private let infoLabel = NSTextField(labelWithString: "")

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 650))

        sceneView.frame = root.bounds
        sceneView.autoresizingMask = [.width, .height]
        sceneView.backgroundColor = .clear
        sceneView.antialiasingMode = .multisampling4X
        sceneView.autoenablesDefaultLighting = false
        sceneView.allowsCameraControl = true
        root.addSubview(sceneView)

        infoLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        infoLabel.textColor = .secondaryLabelColor
        infoLabel.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(infoLabel)
        NSLayoutConstraint.activate([
            infoLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            infoLabel.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -10),
        ])

        view = root
        preferredContentSize = root.frame.size
    }

    func preparePreviewOfFile(at url: URL, completionHandler handler: @escaping (Error?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let model = try ThreeMFLoader.load(url: url)
                let built = SceneBuilder.makeScene(model: model)
                let summary = SceneBuilder.summary(model)
                DispatchQueue.main.async {
                    self.sceneView.scene = built.scene
                    self.sceneView.pointOfView = built.camera
                    let controller = self.sceneView.defaultCameraController
                    controller.interactionMode = .orbitTurntable
                    controller.target = SCNVector3Zero
                    controller.inertiaEnabled = true
                    self.infoLabel.stringValue = summary
                    handler(nil)
                }
            } catch {
                DispatchQueue.main.async { handler(error) }
            }
        }
    }
}
