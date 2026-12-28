import Foundation
import Compression

/// Lettore ZIP minimale (store + deflate, con supporto ZIP64) sufficiente per i pacchetti 3MF.
final class ZipArchive {
    struct Entry {
        let name: String
        let method: UInt16
        let compressedSize: Int
        let uncompressedSize: Int
        let localHeaderOffset: Int
    }

    private let data: Data
    private(set) var entries: [String: Entry] = [:]
    private var lowercased: [String: String] = [:]

    init?(url: URL) {
        guard let d = try? Data(contentsOf: url, options: .mappedIfSafe), d.count >= 22 else { return nil }
        data = d
        guard readCentralDirectory() else { return nil }
    }

    // MARK: - Lettura valori little-endian

    private func u16(_ o: Int) -> Int {
        guard o >= 0, o <= data.count - 2 else { return 0 }
        return data.withUnsafeBytes { Int($0.loadUnaligned(fromByteOffset: o, as: UInt16.self).littleEndian) }
    }

    private func u32(_ o: Int) -> Int {
        guard o >= 0, o <= data.count - 4 else { return 0 }
        return data.withUnsafeBytes { Int($0.loadUnaligned(fromByteOffset: o, as: UInt32.self).littleEndian) }
    }

    private func u64(_ o: Int) -> Int {
        guard o >= 0, o <= data.count - 8 else { return 0 }
        let v = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: o, as: UInt64.self).littleEndian }
        return v > UInt64(Int.max) ? Int.max : Int(v)
    }

    private func readCentralDirectory() -> Bool {
        let count = data.count
        var eocd = -1
        var i = count - 22
        let lowest = max(0, count - 22 - 65_535)
        while i >= lowest {
            if u32(i) == 0x0605_4b50 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { return false }

        var total = u16(eocd + 10)
        var cdOffset = u32(eocd + 16)
        if total == 0xFFFF || cdOffset == 0xFFFF_FFFF {
            let locator = eocd - 20
            guard locator >= 0, u32(locator) == 0x0706_4b50 else { return false }
            let z64 = u64(locator + 8)
            guard z64 <= count - 56, u32(z64) == 0x0606_4b50 else { return false }
            total = u64(z64 + 32)
            cdOffset = u64(z64 + 48)
        }

        guard cdOffset >= 0, cdOffset <= count - 46 else { return false }
        var p = cdOffset
        var n = 0
        while n < total, p <= count - 46, u32(p) == 0x0201_4b50 {
            let method = UInt16(u16(p + 10))
            var compSize = u32(p + 20)
            var uncompSize = u32(p + 24)
            let nameLen = u16(p + 28)
            let extraLen = u16(p + 30)
            let commentLen = u16(p + 32)
            var localOffset = u32(p + 42)
            let nameStart = p + 46
            guard nameStart + nameLen + extraLen <= count else { break }

            // Campo extra ZIP64
            var e = nameStart + nameLen
            let extraEnd = e + extraLen
            while e + 4 <= extraEnd {
                let id = u16(e), size = u16(e + 2)
                if id == 0x0001 {
                    var q = e + 4
                    if uncompSize == 0xFFFF_FFFF { uncompSize = u64(q); q += 8 }
                    if compSize == 0xFFFF_FFFF { compSize = u64(q); q += 8 }
                    if localOffset == 0xFFFF_FFFF { localOffset = u64(q) }
                }
                e += 4 + size
            }

            // Valori impossibili (più grandi dell'archivio stesso): voce scartata.
            guard localOffset >= 0, localOffset <= count - 30, compSize >= 0, compSize <= count else {
                p = nameStart + nameLen + extraLen + commentLen
                n += 1
                continue
            }

            let nameData = data.subdata(in: nameStart..<(nameStart + nameLen))
            let name = String(data: nameData, encoding: .utf8) ?? String(decoding: nameData, as: UTF8.self)
            let key = ZipArchive.normalize(name)
            entries[key] = Entry(name: key, method: method, compressedSize: compSize,
                                 uncompressedSize: uncompSize, localHeaderOffset: localOffset)
            lowercased[key.lowercased()] = key
            p = nameStart + nameLen + extraLen + commentLen
            n += 1
        }
        return !entries.isEmpty
    }

    static func normalize(_ path: String) -> String {
        var s = path.replacingOccurrences(of: "\\", with: "/")
        while s.hasPrefix("/") { s.removeFirst() }
        return s
    }

    func entry(_ path: String) -> Entry? {
        let key = ZipArchive.normalize(path)
        if let e = entries[key] { return e }
        if let k = lowercased[key.lowercased()] { return entries[k] }
        return nil
    }

    /// Estrae il file indicato. Il buffer restituito ha un byte NUL in più in coda
    /// (comodo per i parser che usano strtod); `count - 1` è la dimensione reale.
    func extractPadded(_ path: String, maxSize: Int = 2_000_000_000) -> Data? {
        guard let e = entry(path) else { return nil }
        let off = e.localHeaderOffset
        guard off >= 0, off <= data.count - 30, u32(off) == 0x0403_4b50 else { return nil }
        let start = off + 30 + u16(off + 26) + u16(off + 28)
        guard start <= data.count, e.compressedSize >= 0, e.compressedSize <= data.count - start else { return nil }
        guard maxSize >= 0, e.uncompressedSize >= 0, e.uncompressedSize <= maxSize else { return nil }

        guard let dst = malloc(e.uncompressedSize + 1)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        var written = 0
        switch e.method {
        case 0:
            guard e.compressedSize == e.uncompressedSize else { free(dst); return nil }
            data.withUnsafeBytes { raw in
                if e.uncompressedSize > 0 {
                    memcpy(dst, raw.baseAddress! + start, e.uncompressedSize)
                }
            }
            written = e.uncompressedSize
        case 8:
            if e.uncompressedSize > 0 {
                written = data.withUnsafeBytes { raw -> Int in
                    let src = raw.baseAddress!.assumingMemoryBound(to: UInt8.self) + start
                    return compression_decode_buffer(dst, e.uncompressedSize, src, e.compressedSize, nil, COMPRESSION_ZLIB)
                }
                guard written == e.uncompressedSize else { free(dst); return nil }
            }
        default:
            free(dst)
            return nil
        }
        dst[written] = 0
        return Data(bytesNoCopy: dst, count: written + 1, deallocator: .free)
    }

    /// Estrae il file senza il byte di riempimento.
    func extract(_ path: String, maxSize: Int = 200_000_000) -> Data? {
        guard let d = extractPadded(path, maxSize: maxSize) else { return nil }
        return d.prefix(d.count - 1)
    }
}
