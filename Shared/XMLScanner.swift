import Foundation

/// Scanner XML essenziale e veloce: scorre i tag e i loro attributi senza allocazioni per elemento.
/// I prefissi di namespace vengono scartati (`m:colorgroup` → `colorgroup`, `p:path` → `path`).
/// Il buffer deve essere seguito da almeno un byte NUL (vedi `ZipArchive.extractPadded`).
struct XMLScanner {
    struct Attr {
        var ns: Int
        var nl: Int
        var vs: Int
        var vl: Int
    }

    let base: UnsafePointer<UInt8>
    let count: Int
    private var pos = 0
    private(set) var nameStart = 0
    private(set) var nameLen = 0
    private(set) var isClosing = false
    private(set) var isSelfClosing = false
    private(set) var attrs: [Attr] = []

    init(base: UnsafePointer<UInt8>, count: Int) {
        self.base = base
        self.count = count
        attrs.reserveCapacity(16)
    }

    @inline(__always) private func isWS(_ c: UInt8) -> Bool {
        c == 0x20 || c == 0x0A || c == 0x0D || c == 0x09
    }

    @inline(__always) private func find(_ byte: UInt8, from p: Int) -> Int {
        guard p < count, let f = memchr(base + p, Int32(byte), count - p) else { return count }
        return UnsafeRawPointer(f) - UnsafeRawPointer(base)
    }

    /// Posizione subito dopo la sequenza `a b '>'` (es. "-->", "]]>") oppure fine buffer.
    private func skipPast(_ a: UInt8, _ b: UInt8, from start: Int) -> Int {
        var p = start
        while p < count {
            p = find(0x3E, from: p)
            if p >= count { return count }
            if p >= 2, base[p - 1] == b, base[p - 2] == a { return p + 1 }
            p += 1
        }
        return count
    }

    /// Avanza al prossimo tag (di apertura o chiusura). Restituisce false a fine documento.
    mutating func next() -> Bool {
        while pos < count {
            var p = find(0x3C, from: pos) + 1
            if p >= count { pos = count; return false }
            let c = base[p]
            if c == 0x3F { // <? ... ?>
                p = find(0x3E, from: p)
                pos = min(count, p + 1)
                continue
            }
            if c == 0x21 { // <!-- -->, <![CDATA[ ]]>, <!DOCTYPE >
                if p + 2 < count, base[p + 1] == 0x2D, base[p + 2] == 0x2D {
                    pos = skipPast(0x2D, 0x2D, from: p + 3)
                } else if p + 7 < count, base[p + 1] == 0x5B {
                    pos = skipPast(0x5D, 0x5D, from: p + 1)
                } else {
                    pos = min(count, find(0x3E, from: p) + 1)
                }
                continue
            }

            isClosing = false
            isSelfClosing = false
            attrs.removeAll(keepingCapacity: true)
            if c == 0x2F { isClosing = true; p += 1 }

            var ns = p
            while p < count {
                let ch = base[p]
                if ch == 0x3E || ch == 0x2F || isWS(ch) { break }
                if ch == 0x3A { ns = p + 1 }
                p += 1
            }
            nameStart = ns
            nameLen = p - ns

            while p < count {
                while p < count, isWS(base[p]) { p += 1 }
                if p >= count { break }
                let ch = base[p]
                if ch == 0x3E { p += 1; break }
                if ch == 0x2F { isSelfClosing = true; p += 1; continue }

                var an = p
                while p < count {
                    let a = base[p]
                    if a == 0x3D || a == 0x3E || isWS(a) { break }
                    if a == 0x3A { an = p + 1 }
                    p += 1
                }
                let al = p - an
                while p < count, isWS(base[p]) { p += 1 }
                guard p < count, base[p] == 0x3D else { continue }
                p += 1
                while p < count, isWS(base[p]) { p += 1 }
                guard p < count else { break }
                let q = base[p]
                guard q == 0x22 || q == 0x27 else { continue }
                p += 1
                let vs = p
                p = find(q, from: p)
                attrs.append(Attr(ns: an, nl: al, vs: vs, vl: p - vs))
                if p < count { p += 1 }
            }
            pos = p
            return true
        }
        return false
    }

    // MARK: - Accesso a nome e attributi

    @inline(__always) func nameIs(_ s: StaticString) -> Bool {
        s.utf8CodeUnitCount == nameLen && memcmp(base + nameStart, s.utf8Start, nameLen) == 0
    }

    @inline(__always) func attrIs(_ a: Attr, _ s: StaticString) -> Bool {
        s.utf8CodeUnitCount == a.nl && memcmp(base + a.ns, s.utf8Start, a.nl) == 0
    }

    func attr(_ s: StaticString) -> Attr? {
        for a in attrs where attrIs(a, s) { return a }
        return nil
    }

    func string(_ a: Attr) -> String {
        String(decoding: UnsafeBufferPointer(start: base + a.vs, count: a.vl), as: UTF8.self)
    }

    func string(_ s: StaticString) -> String? {
        attr(s).map { string($0) }
    }

    @inline(__always) func int(_ a: Attr) -> Int {
        var v = 0
        var i = a.vs
        let end = a.vs + a.vl
        var neg = false
        while i < end, isWS(base[i]) { i += 1 }
        if i < end, base[i] == 0x2D { neg = true; i += 1 }
        while i < end {
            let d = Int(base[i]) - 0x30
            if d < 0 || d > 9 { break }
            if v > 1_000_000_000_000 { break } // valore assurdo: niente overflow
            v = v * 10 + d
            i += 1
        }
        return neg ? -v : v
    }

    func int(_ s: StaticString) -> Int? {
        attr(s).map { int($0) }
    }

    @inline(__always) func float(_ a: Attr) -> Float {
        guard a.vl > 0 else { return 0 }
        let p = UnsafeRawPointer(base + a.vs).assumingMemoryBound(to: CChar.self)
        return Float(strtod(p, nil))
    }

    /// Elenco di numeri separati da spazi (es. l'attributo `transform`).
    func floats(_ a: Attr) -> [Float] {
        var out: [Float] = []
        let end = base + a.vs + a.vl
        var p = UnsafeRawPointer(base + a.vs).assumingMemoryBound(to: CChar.self)
        while UnsafeRawPointer(p) < UnsafeRawPointer(end) {
            var next: UnsafeMutablePointer<CChar>?
            let v = strtod(p, &next)
            guard let n = next, UnsafePointer(n) != p else { break }
            out.append(Float(v))
            p = UnsafePointer(n)
        }
        return out
    }
}
