import Foundation

/// The text tags of an MP4 or QuickTime file, read from its boxes as ffprobe reads them: the `mdta` keys of a
/// `meta` box (an iPhone's `.MOV` keeps them in `moov/meta`, ffmpeg in `moov/udta/meta`) and the `©xyz` place.
/// AVFoundation leaves the `udta/meta` ones out, so the phone would lose the clock and place of such a clip.
public enum MP4Meta {
    /// Key → value, e.g. "com.apple.quicktime.creationdate" → "2026-10-16T20:10:00+05:30", "location" → "+15.5527+073.7517/".
    public static func tags(_ url: URL) -> [String: String] {
        guard let moov = moovBox(url) else { return [:] }
        var out: [String: String] = [:]
        for (type, body) in boxes(moov) {
            if type == "meta" { read(meta: body, into: &out) }
            if type == "udta" {
                for (t, b) in boxes(body) {
                    if t == "meta" { read(meta: b, into: &out) }
                    if t == "\u{A9}xyz", b.count > 4, let s = String(data: b.subdata(in: b.startIndex + 4 ..< b.endIndex), encoding: .utf8) {
                        out["location"] = out["location"] ?? s
                    }
                }
            }
        }
        return out
    }

    // MARK: boxes

    /// The `moov` box's contents, found by walking the file's top-level boxes (it may follow a large `mdat`).
    static func moovBox(_ url: URL) -> Data? {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        let end = (try? fh.seekToEnd()) ?? 0
        var off: UInt64 = 0
        while off + 8 <= end {
            try? fh.seek(toOffset: off)
            guard let head = try? fh.read(upToCount: 16), head.count >= 8 else { return nil }
            var size = UInt64(be32(head, 0)), hdr: UInt64 = 8
            if size == 1, head.count >= 16 { size = be64(head, 8); hdr = 16 } else if size == 0 { size = end - off }
            guard size >= hdr else { return nil }
            if fourCC(head, 4) == "moov" {
                guard size - hdr < 64 << 20 else { return nil }
                try? fh.seek(toOffset: off + hdr)
                return try? fh.read(upToCount: Int(size - hdr))
            }
            off += size
        }
        return nil
    }

    /// The child boxes of a box's contents, as (type, contents).
    static func boxes(_ d: Data) -> [(String, Data)] {
        var out: [(String, Data)] = []
        var off = d.startIndex
        while off + 8 <= d.endIndex {
            var size = Int(be32(d, off - d.startIndex)), hdr = 8
            if size == 1, off + 16 <= d.endIndex { size = Int(be64(d, off - d.startIndex + 8)); hdr = 16 } else if size == 0 { size = d.endIndex - off }
            guard size >= hdr, off + size <= d.endIndex else { break }
            out.append((fourCC(d, off - d.startIndex + 4), d.subdata(in: off + hdr ..< off + size)))
            off += size
        }
        return out
    }

    /// A `meta` box with an `mdta` handler: `keys` names the entries, `ilst` holds each value in a `data` box.
    /// It is a full box (4 bytes of version and flags first) in MP4 and a plain one in QuickTime.
    static func read(meta: Data, into out: inout [String: String]) {
        var body = meta
        if meta.count >= 8, fourCC(meta, 4) != "hdlr" { body = meta.subdata(in: meta.startIndex + 4 ..< meta.endIndex) }
        let kids = boxes(body)
        guard let hdlr = kids.first(where: { $0.0 == "hdlr" })?.1, hdlr.count >= 12, fourCC(hdlr, 8) == "mdta",
              let keys = kids.first(where: { $0.0 == "keys" })?.1, keys.count >= 8,
              let ilst = kids.first(where: { $0.0 == "ilst" })?.1 else { return }
        var names: [String] = []
        var off = 8
        for _ in 0 ..< Int(be32(keys, 4)) {
            guard off + 8 <= keys.count else { break }
            let size = Int(be32(keys, off))
            guard size >= 8, off + size <= keys.count else { break }
            let s = keys.startIndex + off + 8
            names.append(String(data: keys.subdata(in: s ..< s + size - 8), encoding: .utf8) ?? "")
            off += size
        }
        for (type, item) in boxes(ilst) {
            guard let tb = type.data(using: .isoLatin1), tb.count == 4 else { continue }
            let index = Int(be32(tb, 0))
            guard index >= 1, index <= names.count, !names[index - 1].isEmpty,
                  let data = boxes(item).first(where: { $0.0 == "data" })?.1, data.count >= 8,
                  be32(data, 0) & 0xFFFFFF == 1,   // well-known type 1: UTF-8 text
                  let s = String(data: data.subdata(in: data.startIndex + 8 ..< data.endIndex), encoding: .utf8) else { continue }
            out[names[index - 1]] = s
        }
    }

    static func be32(_ d: Data, _ i: Int) -> UInt32 {
        let s = d.startIndex + i
        return d[s ..< s + 4].reduce(0) { $0 << 8 | UInt32($1) }
    }

    static func be64(_ d: Data, _ i: Int) -> UInt64 {
        let s = d.startIndex + i
        return d[s ..< s + 8].reduce(0) { $0 << 8 | UInt64($1) }
    }

    static func fourCC(_ d: Data, _ i: Int) -> String {
        let s = d.startIndex + i
        return String(data: d.subdata(in: s ..< s + 4), encoding: .isoLatin1) ?? ""
    }
}
