import Foundation
import AppKit
import SceneKit
import Metal

enum SceneBuilder {
    /// Normali per faccia calcolate nel fragment shader: aspetto "sfaccettato" tipico degli slicer,
    /// senza duplicare i vertici e indipendente dal verso dei triangoli.
    private static let flatShading = """
    #pragma body
    float3 fdx = dfdx(_surface.position);
    float3 fdy = dfdy(_surface.position);
    float3 fn = normalize(cross(fdx, fdy));
    if (dot(fn, _surface.view) < 0.0) { fn = -fn; }
    _surface.normal = fn;
    """

    static func makeScene(model: FlatModel) -> (scene: SCNScene, camera: SCNNode) {
        let scene = SCNScene()
        scene.background.contents = NSColor.clear

        let vertexData = model.positions.withUnsafeBufferPointer { Data(buffer: $0) }
        let source = SCNGeometrySource(data: vertexData, semantic: .vertex,
                                       vectorCount: model.positions.count / 3,
                                       usesFloatComponents: true, componentsPerVector: 3,
                                       bytesPerComponent: MemoryLayout<Float>.size,
                                       dataOffset: 0, dataStride: MemoryLayout<Float>.size * 3)

        var elements: [SCNGeometryElement] = []
        var materials: [SCNMaterial] = []
        for (color, indices) in model.buckets.sorted(by: { $0.value.count > $1.value.count }) where !indices.isEmpty {
            let data = indices.withUnsafeBufferPointer { Data(buffer: $0) }
            elements.append(SCNGeometryElement(data: data, primitiveType: .triangles,
                                               primitiveCount: indices.count / 3,
                                               bytesPerIndex: MemoryLayout<UInt32>.size))
            materials.append(material(color))
        }

        let geometry = SCNGeometry(sources: [source], elements: elements)
        geometry.materials = materials

        // 3MF ha Z verso l'alto, SceneKit Y: ruota e centra il modello sull'origine.
        let node = SCNNode(geometry: geometry)
        let c = model.center
        node.pivot = SCNMatrix4MakeTranslation(CGFloat(c.x), CGFloat(c.y), CGFloat(c.z))
        node.eulerAngles.x = -.pi / 2
        scene.rootNode.addChildNode(node)

        let s = model.size
        let radius = CGFloat(max(0.001, (s.x * s.x + s.y * s.y + s.z * s.z).squareRoot() / 2))
        let fov: CGFloat = 28
        let distance = radius / sin(fov / 2 * .pi / 180) * 1.04

        let camera = SCNCamera()
        camera.fieldOfView = fov
        camera.projectionDirection = .vertical
        camera.automaticallyAdjustsZRange = true
        camera.zNear = Double(radius / 200)
        camera.zFar = Double(distance * 20)
        let cameraNode = SCNNode()
        cameraNode.camera = camera
        let dir = simd_normalize(SIMD3<Double>(-0.62, 0.55, 1.0))
        cameraNode.position = SCNVector3(CGFloat(dir.x) * distance, CGFloat(dir.y) * distance, CGFloat(dir.z) * distance)
        cameraNode.look(at: SCNVector3Zero)
        scene.rootNode.addChildNode(cameraNode)

        // Luci solidali alla camera: il modello resta leggibile da qualunque angolazione.
        let ambient = SCNLight()
        ambient.type = .ambient
        ambient.intensity = 300
        let ambientNode = SCNNode()
        ambientNode.light = ambient
        scene.rootNode.addChildNode(ambientNode)

        let key = SCNLight()
        key.type = .directional
        key.intensity = 900
        let keyNode = SCNNode()
        keyNode.light = key
        keyNode.eulerAngles = SCNVector3(-0.55, -0.45, 0)
        cameraNode.addChildNode(keyNode)

        let fill = SCNLight()
        fill.type = .directional
        fill.intensity = 260
        let fillNode = SCNNode()
        fillNode.light = fill
        fillNode.eulerAngles = SCNVector3(0.35, 0.7, 0)
        cameraNode.addChildNode(fillNode)

        return (scene, cameraNode)
    }

    private static func material(_ rgba: UInt32) -> SCNMaterial {
        // I colori molto scuri vengono schiariti un filo, altrimenti la forma non si legge.
        func channel(_ shift: UInt32) -> CGFloat {
            let v = CGFloat((rgba >> shift) & 0xFF) / 255
            return 0.07 + v * 0.93
        }
        let m = SCNMaterial()
        m.lightingModel = .blinn
        m.diffuse.contents = NSColor(srgbRed: channel(24), green: channel(16), blue: channel(8), alpha: 1)
        m.specular.contents = NSColor(white: 0.18, alpha: 1)
        m.shininess = 0.25
        m.isDoubleSided = true
        m.shaderModifiers = [.surface: flatShading]
        return m
    }

    /// Rendering fuori schermo con sfondo trasparente (usato per le miniature).
    static func snapshot(model: FlatModel, pixelSize: CGSize) -> CGImage? {
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        let (scene, camera) = makeScene(model: model)
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = scene
        renderer.pointOfView = camera
        renderer.autoenablesDefaultLighting = false
        let image = renderer.snapshot(atTime: 0, with: pixelSize, antialiasingMode: .multisampling4X)
        return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    static func summary(_ model: FlatModel) -> String {
        let s = model.size
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 1
        f.minimumFractionDigits = 0
        func n(_ v: Float) -> String { f.string(from: NSNumber(value: v)) ?? "\(v)" }
        let tf = NumberFormatter()
        tf.numberStyle = .decimal
        let tris = tf.string(from: NSNumber(value: model.triangleCount)) ?? "\(model.triangleCount)"
        return "\(n(s.x)) × \(n(s.y)) × \(n(s.z)) mm  ·  \(tris) triangoli"
    }
}
