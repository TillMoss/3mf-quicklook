import Foundation
import CoreGraphics
import ImageIO
import simd

enum ThreeMFError: LocalizedError {
    case notAnArchive
    case noModel
    case empty
    case tooLarge

    var errorDescription: String? {
        switch self {
        case .notAnArchive: return "Il file non è un archivio 3MF valido."
        case .noModel: return "Nel file 3MF non è stato trovato alcun modello."
        case .empty: return "Il modello 3MF non contiene geometria."
        case .tooLarge: return "Il modello 3MF è troppo grande per l'anteprima."
        }
    }
}

/// Modello appiattito pronto per il rendering: vertici condivisi (in mm, Z verso l'alto)
/// e triangoli raggruppati per colore (0xRRGGBBFF).
final class FlatModel {
    var positions: [Float] = []
    var buckets: [UInt32: [UInt32]] = [:]
    var boundsMin = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
    var boundsMax = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
    var triangleCount = 0

    var size: SIMD3<Float> { boundsMax - boundsMin }
    var center: SIMD3<Float> { (boundsMax + boundsMin) * 0.5 }
}

enum ThreeMFLoader {
    static let defaultColor: UInt32 = 0x8FA3B8FF

    // MARK: - Strutture intermedie

    private struct Component {
        var path: String?
        var objectID: Int
        var transform: simd_float4x4
    }

    private final class RawObject {
        var vertices: [Float] = []
        var indices: [UInt32] = []
        var triColor: [UInt32]?
        var triPaint: [UInt8]?
        var components: [Component] = []
        var color: UInt32 = 0
    }

    private final class ModelFile {
        var objects: [Int: RawObject] = [:]
        var items: [Component] = []
        var unitScale: Float = 1
    }

    private struct BambuConfig {
        var filamentColors: [UInt32] = []
        var objectExtruder: [Int: Int] = [:]
        var partExtruder: [Int: [Int: Int]] = [:]
        var hiddenParts: [Int: Set<Int>] = [:]

        func color(extruder: Int?) -> UInt32 {
            guard let e = extruder, e >= 1, e <= filamentColors.count else { return 0 }
            return filamentColors[e - 1]
        }
    }

    // MARK: - API pubblica

    /// Carica e appiattisce il modello. `maxModelBytes` limita la dimensione (non compressa) dell'XML.
    static func load(url: URL, maxModelBytes: Int = 1_500_000_000,
                     maxTriangles: Int = 30_000_000) throws -> FlatModel {
        guard let zip = ZipArchive(url: url) else { throw ThreeMFError.notAnArchive }
        guard let rootPath = rootModelPath(zip) else { throw ThreeMFError.noModel }

        // Il limite di memoria si applica a ciò che viene davvero estratto: ogni file modello
        // è contato una volta sola (per nome reale nell'archivio) e scalato dal budget.
        var budget = maxModelBytes
        var parsedByEntry: [String: ModelFile] = [:]
        var files: [String: ModelFile] = [:]

        func charge(_ entry: ZipArchive.Entry) throws {
            guard entry.uncompressedSize >= 0, entry.uncompressedSize <= budget else { throw ThreeMFError.tooLarge }
            budget -= entry.uncompressedSize
        }

        guard let rootEntry = zip.entry(rootPath) else { throw ThreeMFError.noModel }
        try charge(rootEntry)
        guard let root = parseModel(zip: zip, path: rootEntry.name) else { throw ThreeMFError.noModel }
        files[rootPath] = root
        parsedByEntry[rootEntry.name] = root

        // File modello referenziati (estensione "production", usata da Bambu Studio / OrcaSlicer).
        var pending = referencedPaths(in: root).subtracting(files.keys)
        var rounds = 0
        while !pending.isEmpty, rounds < 4 {
            var toParse: [String] = []
            var aliases: [(path: String, entry: String)] = []
            for p in pending.sorted() {
                guard let e = zip.entry(p), e.name.lowercased().hasSuffix(".model") else {
                    files[p] = ModelFile()
                    continue
                }
                aliases.append((p, e.name))
                if parsedByEntry[e.name] == nil, !toParse.contains(e.name) {
                    try charge(e)
                    toParse.append(e.name)
                }
            }
            var parsed = [ModelFile?](repeating: nil, count: toParse.count)
            let lock = NSLock()
            DispatchQueue.concurrentPerform(iterations: toParse.count) { i in
                let m = parseModel(zip: zip, path: toParse[i])
                lock.lock(); parsed[i] = m; lock.unlock()
            }
            var next = Set<String>()
            for (i, name) in toParse.enumerated() {
                let m = parsed[i] ?? ModelFile()
                parsedByEntry[name] = m
                next.formUnion(referencedPaths(in: m))
            }
            for a in aliases { files[a.path] = parsedByEntry[a.entry] ?? ModelFile() }
            pending = next.subtracting(files.keys)
            rounds += 1
        }

        let config = bambuConfig(zip)
        let flat = FlatModel()
        let unit = root.unitScale

        // Limiti complessivi sull'espansione di componenti e istanze: un file che ripete
        // lo stesso oggetto a cascata non può gonfiare la geometria senza controllo.
        let maxVertices = maxTriangles * 2
        let maxInstances = 200_000
        var visited = 0
        var processedTriangles = 0
        var overBudget = false
        var active = Set<ObjectIdentifier>()

        func emit(_ obj: RawObject, _ t: simd_float4x4, _ baseColor: UInt32) {
            let vcount = obj.vertices.count / 3
            guard vcount > 0, obj.indices.count >= 3, !overBudget else { return }
            // Si conta il lavoro svolto, non solo i triangoli validi finiti nel modello.
            processedTriangles += obj.indices.count / 3
            guard processedTriangles <= maxTriangles,
                  flat.positions.count / 3 + vcount <= maxVertices else {
                overBudget = true
                return
            }
            let base = UInt32(flat.positions.count / 3)
            flat.positions.reserveCapacity(flat.positions.count + obj.vertices.count)
            var mn = flat.boundsMin, mx = flat.boundsMax
            obj.vertices.withUnsafeBufferPointer { v in
                for i in 0..<vcount {
                    let p = t * SIMD4<Float>(v[i * 3], v[i * 3 + 1], v[i * 3 + 2], 1)
                    let w = SIMD3<Float>(p.x, p.y, p.z) * unit
                    mn = simd_min(mn, w)
                    mx = simd_max(mx, w)
                    flat.positions.append(w.x)
                    flat.positions.append(w.y)
                    flat.positions.append(w.z)
                }
            }
            flat.boundsMin = mn
            flat.boundsMax = mx

            let fallback = baseColor != 0 ? baseColor : defaultColor
            let triCount = obj.indices.count / 3
            let limit = UInt32(vcount)
            var current = fallback
            var bucket = flat.buckets[current] ?? []
            for tIdx in 0..<triCount {
                let a = obj.indices[tIdx * 3], b = obj.indices[tIdx * 3 + 1], c = obj.indices[tIdx * 3 + 2]
                guard a < limit, b < limit, c < limit else { continue }
                var color = fallback
                if let paint = obj.triPaint, paint[tIdx] != 0 {
                    let pc = config.color(extruder: Int(paint[tIdx]))
                    if pc != 0 { color = pc }
                } else if let tc = obj.triColor, tc[tIdx] != 0 {
                    color = tc[tIdx]
                }
                if color != current {
                    flat.buckets[current] = bucket
                    current = color
                    bucket = flat.buckets[current] ?? []
                }
                bucket.append(a + base)
                bucket.append(b + base)
                bucket.append(c + base)
                flat.triangleCount += 1
            }
            flat.buckets[current] = bucket
        }

        func instantiate(_ file: ModelFile, _ id: Int, _ t: simd_float4x4, _ inherited: UInt32,
                         _ bambuObject: Int?, _ depth: Int) {
            // Ogni riferimento visitato consuma budget, anche se poi non produce geometria.
            visited += 1
            guard visited <= maxInstances else { overBudget = true; return }
            guard depth < 16, !overBudget, let obj = file.objects[id] else { return }
            let key = ObjectIdentifier(obj)
            guard !active.contains(key) else { return } // riferimento circolare
            active.insert(key)
            defer { active.remove(key) }
            let color = obj.color != 0 ? obj.color : inherited
            emit(obj, t, color)
            for comp in obj.components {
                visited += 1
                if visited > maxInstances { overBudget = true }
                if overBudget { return }
                var target = file
                if let p = comp.path {
                    guard let f = files[p] else { continue }
                    target = f
                }
                var childColor = color
                if let bo = bambuObject {
                    if config.hiddenParts[bo]?.contains(comp.objectID) == true { continue }
                    let ext = config.partExtruder[bo]?[comp.objectID] ?? config.objectExtruder[bo]
                    let c = config.color(extruder: ext)
                    if c != 0 { childColor = c }
                }
                instantiate(target, comp.objectID, t * comp.transform, childColor, nil, depth + 1)
            }
        }

        for item in root.items {
            var target = root
            if let p = item.path {
                guard let f = files[p] else { continue }
                target = f
            }
            let base = config.color(extruder: config.objectExtruder[item.objectID])
            instantiate(target, item.objectID, item.transform, base, item.objectID, 0)
        }

        // File senza sezione <build>: mostra comunque tutti gli oggetti con geometria.
        if flat.triangleCount == 0 {
            for (_, f) in files {
                for (_, obj) in f.objects { emit(obj, matrix_identity_float4x4, obj.color) }
            }
        }

        guard !overBudget else { throw ThreeMFError.tooLarge }
        guard flat.triangleCount > 0 else { throw ThreeMFError.empty }
        return flat
    }

    /// Immagine di anteprima incorporata nel pacchetto (se presente e di dimensione sensata).
    static func embeddedThumbnail(url: URL) -> CGImage? {
        guard let zip = ZipArchive(url: url) else { return nil }
        var candidates: [String] = []
        var cover: [String] = []
        var standard: [String] = []
        if let rels = zip.extractPadded("_rels/.rels", maxSize: 4_000_000) {
            rels.withUnsafeBytes { raw in
                var sc = XMLScanner(base: raw.baseAddress!.assumingMemoryBound(to: UInt8.self), count: rels.count - 1)
                while sc.next() {
                    guard !sc.isClosing, sc.nameIs("Relationship"),
                          let type = sc.string("Type"), let target = sc.string("Target") else { continue }
                    if type.hasSuffix("cover-thumbnail-middle") { cover.append(target) }
                    else if type.hasSuffix("metadata/thumbnail") { standard.append(target) }
                }
            }
        }
        candidates += cover + standard
        candidates += ["Metadata/plate_1.png", "Metadata/thumbnail.png", "Metadata/thumbnail.jpg",
                       "Metadata/thumbnail.jpeg", "thumbnail.png"]
        for path in candidates {
            guard let e = zip.entry(path), e.uncompressedSize > 0, e.uncompressedSize < 40_000_000,
                  let data = zip.extract(path, maxSize: 40_000_000),
                  let src = CGImageSourceCreateWithData(data as CFData, nil),
                  let img = CGImageSourceCreateImageAtIndex(src, 0, nil),
                  img.width >= 96, img.height >= 96 else { continue }
            return img
        }
        return nil
    }

    // MARK: - Pacchetto

    private static func rootModelPath(_ zip: ZipArchive) -> String? {
        if let rels = zip.extractPadded("_rels/.rels", maxSize: 4_000_000) {
            var found: String?
            rels.withUnsafeBytes { raw in
                var sc = XMLScanner(base: raw.baseAddress!.assumingMemoryBound(to: UInt8.self), count: rels.count - 1)
                while sc.next() {
                    guard !sc.isClosing, sc.nameIs("Relationship"),
                          let type = sc.string("Type"), type.hasSuffix("/3dmodel"),
                          let target = sc.string("Target") else { continue }
                    found = target
                    break
                }
            }
            if let f = found, let e = zip.entry(f) { return e.name }
        }
        if let e = zip.entry("3D/3dmodel.model") { return e.name }
        return zip.entries.keys.filter { $0.lowercased().hasSuffix(".model") }.sorted().first
    }

    private static func referencedPaths(in file: ModelFile) -> Set<String> {
        var out = Set<String>()
        for i in file.items { if let p = i.path { out.insert(p) } }
        for (_, o) in file.objects {
            for c in o.components { if let p = c.path { out.insert(p) } }
        }
        return out
    }

    // MARK: - Parsing del modello

    private static func parseModel(zip: ZipArchive, path: String) -> ModelFile? {
        guard let data = zip.extractPadded(path) else { return nil }
        let file = ModelFile()
        data.withUnsafeBytes { raw in
            let base = raw.baseAddress!.assumingMemoryBound(to: UInt8.self)
            var sc = XMLScanner(base: base, count: data.count - 1)
            var groups: [Int: [UInt32]] = [:]
            var groupID: Int?
            var groupColors: [UInt32] = []
            var obj: RawObject?
            var objID = 0
            var objPID: Int?
            var inBuild = false

            while sc.next() {
                if sc.isClosing {
                    if sc.nameIs("object") {
                        if let o = obj { file.objects[objID] = o }
                        obj = nil
                    } else if sc.nameIs("colorgroup") || sc.nameIs("basematerials") {
                        if let g = groupID { groups[g] = groupColors }
                        groupID = nil
                    } else if sc.nameIs("build") {
                        inBuild = false
                    }
                    continue
                }

                if sc.nameIs("vertex") {
                    guard let o = obj else { continue }
                    var x: Float = 0, y: Float = 0, z: Float = 0
                    for a in sc.attrs where a.nl == 1 {
                        switch base[a.ns] {
                        case 0x78: x = sc.float(a)
                        case 0x79: y = sc.float(a)
                        case 0x7A: z = sc.float(a)
                        default: break
                        }
                    }
                    o.vertices.append(x)
                    o.vertices.append(y)
                    o.vertices.append(z)
                } else if sc.nameIs("triangle") {
                    guard let o = obj else { continue }
                    var v1 = 0, v2 = 0, v3 = 0
                    var pid: Int? = objPID
                    var p1: Int?
                    var paint: UInt8 = 0
                    for a in sc.attrs {
                        let p = base + a.ns
                        if a.nl == 2 {
                            if p[0] == 0x76 {
                                switch p[1] {
                                case 0x31: v1 = sc.int(a)
                                case 0x32: v2 = sc.int(a)
                                case 0x33: v3 = sc.int(a)
                                default: break
                                }
                            } else if p[0] == 0x70, p[1] == 0x31 {
                                p1 = sc.int(a)
                            }
                        } else if a.nl == 3 {
                            if sc.attrIs(a, "pid") { pid = sc.int(a) }
                        } else if a.nl == 11 || a.nl == 16 {
                            if sc.attrIs(a, "paint_color") || sc.attrIs(a, "mmu_segmentation") {
                                paint = decodePaint(base + a.vs, a.vl)
                            }
                        }
                    }
                    guard v1 >= 0, v2 >= 0, v3 >= 0 else { continue }
                    let triIndex = o.indices.count / 3
                    o.indices.append(UInt32(truncatingIfNeeded: v1))
                    o.indices.append(UInt32(truncatingIfNeeded: v2))
                    o.indices.append(UInt32(truncatingIfNeeded: v3))

                    var color: UInt32 = 0
                    if let p1 = p1, let pid = pid, let g = groups[pid], p1 >= 0, p1 < g.count { color = g[p1] }
                    if color != 0 || o.triColor != nil {
                        if o.triColor == nil { o.triColor = [UInt32](repeating: 0, count: triIndex) }
                        o.triColor!.append(color)
                    }
                    if paint != 0 || o.triPaint != nil {
                        if o.triPaint == nil { o.triPaint = [UInt8](repeating: 0, count: triIndex) }
                        o.triPaint!.append(paint)
                    }
                } else if sc.nameIs("object") {
                    let o = RawObject()
                    objID = sc.int("id") ?? 0
                    objPID = sc.int("pid")
                    if let pid = objPID, let g = groups[pid], !g.isEmpty {
                        let idx = sc.int("pindex") ?? 0
                        o.color = g[min(max(idx, 0), g.count - 1)]
                    }
                    obj = o
                    if sc.isSelfClosing { file.objects[objID] = o; obj = nil }
                } else if sc.nameIs("component") {
                    guard let o = obj, let id = sc.int("objectid") else { continue }
                    o.components.append(Component(path: sc.string("path").map(ZipArchive.normalize),
                                                  objectID: id,
                                                  transform: transform(sc, sc.attr("transform"))))
                } else if sc.nameIs("item") {
                    guard inBuild, let id = sc.int("objectid") else { continue }
                    file.items.append(Component(path: sc.string("path").map(ZipArchive.normalize),
                                                objectID: id,
                                                transform: transform(sc, sc.attr("transform"))))
                } else if sc.nameIs("build") {
                    inBuild = !sc.isSelfClosing
                } else if sc.nameIs("colorgroup") || sc.nameIs("basematerials") {
                    groupID = sc.int("id")
                    groupColors = []
                    if sc.isSelfClosing, let g = groupID { groups[g] = []; groupID = nil }
                } else if sc.nameIs("color") {
                    if groupID != nil, let a = sc.attr("color") { groupColors.append(parseColor(base + a.vs, a.vl)) }
                } else if sc.nameIs("base") {
                    if groupID != nil {
                        if let a = sc.attr("displaycolor") { groupColors.append(parseColor(base + a.vs, a.vl)) }
                        else { groupColors.append(0) }
                    }
                } else if sc.nameIs("model") {
                    switch sc.string("unit") ?? "millimeter" {
                    case "micron": file.unitScale = 0.001
                    case "centimeter": file.unitScale = 10
                    case "inch": file.unitScale = 25.4
                    case "foot": file.unitScale = 304.8
                    case "meter": file.unitScale = 1000
                    default: file.unitScale = 1
                    }
                }
            }
        }
        return file
    }

    /// Matrice 3MF (12 valori, convenzione a vettori riga) → matrice simd a vettori colonna.
    private static func transform(_ sc: XMLScanner, _ attr: XMLScanner.Attr?) -> simd_float4x4 {
        guard let a = attr else { return matrix_identity_float4x4 }
        let m = sc.floats(a)
        guard m.count >= 12 else { return matrix_identity_float4x4 }
        return simd_float4x4(columns: (
            SIMD4<Float>(m[0], m[1], m[2], 0),
            SIMD4<Float>(m[3], m[4], m[5], 0),
            SIMD4<Float>(m[6], m[7], m[8], 0),
            SIMD4<Float>(m[9], m[10], m[11], 1)
        ))
    }

    @inline(__always) private static func hex(_ c: UInt8) -> Int {
        switch c {
        case 0x30...0x39: return Int(c) - 0x30
        case 0x41...0x46: return Int(c) - 0x41 + 10
        case 0x61...0x66: return Int(c) - 0x61 + 10
        default: return -1
        }
    }

    /// "#RRGGBB" o "#RRGGBBAA" → 0xRRGGBBFF (l'alfa viene ignorato; 0 = colore non valido).
    private static func parseColor(_ p: UnsafePointer<UInt8>, _ len: Int) -> UInt32 {
        var i = 0
        while i < len, p[i] == 0x20 { i += 1 }
        if i < len, p[i] == 0x23 { i += 1 }
        guard len - i >= 6 else { return 0 }
        var v: UInt32 = 0
        for k in 0..<6 {
            let h = hex(p[i + k])
            guard h >= 0 else { return 0 }
            v = (v << 4) | UInt32(h)
        }
        return (v << 8) | 0xFF
    }

    private static func parseColor(_ s: String) -> UInt32 {
        let bytes = Array(s.utf8)
        return bytes.withUnsafeBufferPointer { parseColor($0.baseAddress!, bytes.count) }
    }

    /// Decodifica la pittura multicolore per triangolo (Bambu `paint_color`, Prusa `mmu_segmentation`).
    /// Per i triangoli suddivisi restituisce l'estrusore prevalente tra le foglie (approssimazione).
    private static func decodePaint(_ p: UnsafePointer<UInt8>, _ len: Int) -> UInt8 {
        guard len > 0 else { return 0 }
        if len == 1 {
            let n = hex(p[0])
            return (n > 0 && n & 3 == 0 && n >> 2 < 3) ? UInt8(n >> 2) : 0
        }
        var counts = [Int](repeating: 0, count: 32)
        var i = len - 1
        while i >= 0 {
            let n = hex(p[i])
            i -= 1
            guard n >= 0 else { continue }
            if n & 3 != 0 { continue } // nodo interno
            var state = n >> 2
            if state == 3 {
                guard i >= 0 else { break }
                let ext = hex(p[i])
                i -= 1
                state = 3 + max(ext, 0)
            }
            if state < counts.count { counts[state] += 1 }
        }
        var best = 0
        for s in 1..<counts.count where counts[s] > counts[best] { best = s }
        return UInt8(best)
    }

    // MARK: - Impostazioni Bambu Studio / OrcaSlicer

    private static func bambuConfig(_ zip: ZipArchive) -> BambuConfig {
        var cfg = BambuConfig()
        if let data = zip.extract("Metadata/project_settings.config", maxSize: 50_000_000),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let colors = json["filament_colour"] as? [String] {
            cfg.filamentColors = colors.map { parseColor($0) }
        }
        if let data = zip.extractPadded("Metadata/model_settings.config", maxSize: 200_000_000) {
            data.withUnsafeBytes { raw in
                var sc = XMLScanner(base: raw.baseAddress!.assumingMemoryBound(to: UInt8.self), count: data.count - 1)
                var object: Int?
                var part: Int?
                while sc.next() {
                    if sc.isClosing {
                        if sc.nameIs("part") { part = nil }
                        else if sc.nameIs("object") { object = nil; part = nil }
                        continue
                    }
                    if sc.nameIs("object") {
                        object = sc.int("id")
                        part = nil
                    } else if sc.nameIs("part") {
                        part = sc.int("id")
                        if let o = object, let p = part, let sub = sc.string("subtype"), sub != "normal_part" {
                            cfg.hiddenParts[o, default: []].insert(p)
                        }
                        if sc.isSelfClosing { part = nil }
                    } else if sc.nameIs("metadata") {
                        guard let o = object, sc.string("key") == "extruder", let v = sc.int("value") else { continue }
                        if let p = part { cfg.partExtruder[o, default: [:]][p] = v }
                        else { cfg.objectExtruder[o] = v }
                    }
                }
            }
        }
        return cfg
    }
}
