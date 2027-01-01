import Foundation
#if canImport(Compression)
import Compression
#endif

/// APK 里 AndroidManifest.xml（二进制 AXML）的最小解析：
/// zip 中央目录找条目 → deflate 解压 → AXML string pool + start element 属性。
struct APKInfo {
    var package: String?
    var versionCode: Int?
    var versionName: String?
    var label: String?
    var labelResId: UInt32?   // label 是 @string 引用时记录资源 id，靠 resources.arsc 解析
}

enum APKParseError: LocalizedError {
    case notZip
    case manifestMissing
    case unsupportedMethod(Int)
    case inflateFailed
    case badAXML(String)
    var errorDescription: String? {
        switch self {
        case .notZip: return "不是有效的 APK/zip 文件"
        case .manifestMissing: return "APK 里没找到要解析的条目"
        case .unsupportedMethod(let m): return "APK 条目压缩方式不支持（method \(m)）"
        case .inflateFailed: return "AndroidManifest.xml 解压失败"
        case .badAXML(let s): return "AndroidManifest.xml 解析失败：\(s)"
        }
    }
}

enum APKParser {
    static func parse(file: URL) throws -> APKInfo {
        let manifest = try extractEntry(from: file, name: "AndroidManifest.xml")
        var info = try parseAXML(manifest)
        if info.label == nil, let resId = info.labelResId,
           let arsc = try? extractEntry(from: file, name: "resources.arsc") {
            info.label = resolveStringResource(arsc, resId: resId)
        }
        return info
    }

    // MARK: zip
    private static func extractEntry(from file: URL, name entryName: String) throws -> Data {
        let fh = try FileHandle(forReadingFrom: file)
        defer { try? fh.close() }
        let fileSize = try fh.seekToEnd()
        guard fileSize > 22 else { throw APKParseError.notZip }
        // 找 EOCD（尾部最多 64KB + 22）
        let tailLen = min(fileSize, 65557)
        try fh.seek(toOffset: fileSize - tailLen)
        guard let tail = try fh.read(upToCount: Int(tailLen)) else { throw APKParseError.notZip }
        var eocd: Int? = nil
        if tail.count >= 22 {
            for i in stride(from: tail.count - 22, through: 0, by: -1) {
                if u32(tail, i) == 0x06054b50 { eocd = i; break }
            }
        }
        guard let e = eocd else { throw APKParseError.notZip }
        let cdCount = Int(u16(tail, e + 10))
        let cdOffset = UInt64(u32(tail, e + 16))
        let cdSize = Int(u32(tail, e + 12))
        guard cdSize > 0, cdOffset + UInt64(cdSize) <= fileSize else { throw APKParseError.notZip }
        try fh.seek(toOffset: cdOffset)
        guard let cd = try fh.read(upToCount: cdSize) else { throw APKParseError.notZip }
        var pos = 0
        var found: (method: Int, compSize: Int, uncompSize: Int, localOffset: UInt64)?
        for _ in 0..<cdCount {
            guard pos + 46 <= cd.count, u32(cd, pos) == 0x02014b50 else { break }
            let method = Int(u16(cd, pos + 10))
            let compSize = Int(u32(cd, pos + 20))
            let uncompSize = Int(u32(cd, pos + 24))
            let nameLen = Int(u16(cd, pos + 28))
            let extraLen = Int(u16(cd, pos + 30))
            let commentLen = Int(u16(cd, pos + 32))
            let localOffset = UInt64(u32(cd, pos + 42))
            if pos + 46 + nameLen <= cd.count {
                let name = String(data: cd.subdata(in: (pos + 46)..<(pos + 46 + nameLen)), encoding: .utf8) ?? ""
                if name == entryName {
                    found = (method, compSize, uncompSize, localOffset)
                    break
                }
            }
            pos += 46 + nameLen + extraLen + commentLen
        }
        guard let entry = found else { throw APKParseError.manifestMissing }
        // 本地头
        try fh.seek(toOffset: entry.localOffset)
        guard let lh = try fh.read(upToCount: 30), lh.count == 30, u32(lh, 0) == 0x04034b50 else {
            throw APKParseError.notZip
        }
        let lNameLen = Int(u16(lh, 26))
        let lExtraLen = Int(u16(lh, 28))
        try fh.seek(toOffset: entry.localOffset + 30 + UInt64(lNameLen + lExtraLen))
        guard let comp = try fh.read(upToCount: entry.compSize), comp.count == entry.compSize else {
            throw APKParseError.notZip
        }
        switch entry.method {
        case 0:
            return comp
        case 8:
            guard let out = inflateRaw(comp, expectedSize: entry.uncompSize) else {
                throw APKParseError.inflateFailed
            }
            return out
        default:
            throw APKParseError.unsupportedMethod(entry.method)
        }
    }

    private static func inflateRaw(_ data: Data, expectedSize: Int) -> Data? {
        #if canImport(Compression)
        guard expectedSize > 0 else { return nil }
        var dst = [UInt8](repeating: 0, count: expectedSize)
        let written = data.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Int in
            guard let base = src.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return 0 }
            return compression_decode_buffer(&dst, expectedSize, base, data.count, nil, COMPRESSION_ZLIB)
        }
        guard written == expectedSize else { return nil }
        return Data(dst)
        #else
        return nil
        #endif
    }

    // MARK: AXML
    private static func parseAXML(_ data: Data) throws -> APKInfo {
        guard data.count >= 8, u32(data, 0) == 0x00080003 else {
            throw APKParseError.badAXML("文件头不对")
        }
        var strings: [String] = []
        var info = APKInfo()
        var pos = Int(u16(data, 2))  // 文件头 headerSize，一般 8
        if pos < 8 { pos = 8 }
        while pos + 8 <= data.count {
            let type = u16(data, pos)
            let headerSize = Int(u16(data, pos + 2))
            let chunkSize = Int(u32(data, pos + 4))
            guard chunkSize >= 8, pos + chunkSize <= data.count + 8 else { break }
            switch type {
            case 0x0001:  // string pool
                strings = parseStringPool(data, chunkStart: pos)
            case 0x0102:  // start element
                parseStartElement(data, chunkStart: pos, headerSize: headerSize,
                                  strings: strings, info: &info)
            default:
                break
            }
            if chunkSize <= 0 { break }
            pos += chunkSize
        }
        if info.package == nil && info.versionCode == nil {
            throw APKParseError.badAXML("没读到 package/versionCode（string pool \(strings.count) 条）")
        }
        return info
    }

    private static func parseStringPool(_ data: Data, chunkStart: Int) -> [String] {
        guard chunkStart + 28 <= data.count else { return [] }
        let stringCount = Int(u32(data, chunkStart + 8))
        let flags = u32(data, chunkStart + 16)
        let stringsStart = Int(u32(data, chunkStart + 20))
        let isUTF8 = (flags & 0x100) != 0
        let headerSize = Int(u16(data, chunkStart + 2))
        var result: [String] = []
        result.reserveCapacity(stringCount)
        for i in 0..<stringCount {
            let offPos = chunkStart + headerSize + i * 4
            guard offPos + 4 <= data.count else { result.append(""); continue }
            let start = chunkStart + stringsStart + Int(u32(data, offPos))
            result.append(isUTF8 ? readUTF8PoolString(data, start) : readUTF16PoolString(data, start))
        }
        return result
    }

    private static func readUTF8PoolString(_ data: Data, _ start: Int) -> String {
        var p = start
        func len8() -> Int {
            guard p < data.count else { return 0 }
            var v = Int(data[p]); p += 1
            if v & 0x80 != 0 {
                guard p < data.count else { return 0 }
                v = ((v & 0x7F) << 8) | Int(data[p]); p += 1
            }
            return v
        }
        _ = len8()              // 字符数
        let byteLen = len8()    // 字节数
        guard p >= 0, p + byteLen <= data.count else { return "" }
        return String(data: data.subdata(in: p..<(p + byteLen)), encoding: .utf8) ?? ""
    }

    private static func readUTF16PoolString(_ data: Data, _ start: Int) -> String {
        var p = start
        guard p + 2 <= data.count else { return "" }
        var len = Int(u16(data, p)); p += 2
        if len & 0x8000 != 0 {
            guard p + 2 <= data.count else { return "" }
            len = ((len & 0x7FFF) << 16) | Int(u16(data, p)); p += 2
        }
        guard len >= 0, p + len * 2 <= data.count else { return "" }
        return String(data: data.subdata(in: p..<(p + len * 2)), encoding: .utf16LittleEndian) ?? ""
    }

    private static func parseStartElement(_ data: Data, chunkStart: Int, headerSize: Int,
                                          strings: [String], info: inout APKInfo) {
        // ResXMLTree_node(16) + attrExt: ns,name,attributeStart,attributeSize,attributeCount,...
        let ext = chunkStart + 16
        guard ext + 20 <= data.count else { return }
        let nameIdx = Int(u32(data, ext + 4))
        let element = strings.indices.contains(nameIdx) ? strings[nameIdx] : ""
        guard element == "manifest" || element == "application" || element == "activity" || element == "activity-alias" else { return }
        let attrStart = Int(u16(data, ext + 8))
        let attrSize = Int(u16(data, ext + 10))
        let attrCount = Int(u16(data, ext + 12))
        guard attrSize >= 20 else { return }
        for i in 0..<attrCount {
            let a = ext + attrStart + i * attrSize
            guard a + 20 <= data.count else { break }
            let aNameIdx = Int(u32(data, a + 4))
            let rawIdx = u32(data, a + 8)
            let dataType = data[a + 15]
            let dataVal = u32(data, a + 16)
            let aName = strings.indices.contains(aNameIdx) ? strings[aNameIdx] : ""
            let rawString: String? = (rawIdx != 0xFFFFFFFF && strings.indices.contains(Int(rawIdx)))
                ? strings[Int(rawIdx)] : nil
            // typed string 值
            let typedString: String? = (dataType == 0x03 && strings.indices.contains(Int(dataVal)))
                ? strings[Int(dataVal)] : nil
            let stringValue = rawString ?? typedString
            switch (element, aName) {
            case ("manifest", "package"):
                info.package = stringValue
            case ("manifest", "versionCode"):
                if dataType == 0x10 || dataType == 0x11 {
                    info.versionCode = Int(Int32(bitPattern: dataVal))
                } else if let s = stringValue {
                    info.versionCode = Int(s)
                }
            case ("manifest", "versionName"):
                info.versionName = stringValue
            case ("application", "label"), ("activity", "label"), ("activity-alias", "label"):
                if let stringValue, !stringValue.isEmpty {
                    if info.label == nil { info.label = stringValue }
                } else if dataType == 0x01, dataVal != 0 {
                    // @string 引用，记资源 id 后解析 resources.arsc
                    if info.labelResId == nil { info.labelResId = dataVal }
                }
            default:
                break
            }
        }
    }


    // MARK: resources.arsc 字符串资源解析（label = @string/xxx 时）
    /// 按资源 id（package<<24 | type<<16 | entry）找字符串，优先中文配置，其次默认配置
    static func resolveStringResource(_ data: Data, resId: UInt32) -> String? {
        guard data.count >= 12, u16(data, 0) == 0x0002 else { return nil }
        let headerSize = Int(u16(data, 2))
        let typeIdWanted = Int((resId >> 16) & 0xff)
        let entryWanted = Int(resId & 0xffff)
        var globalStrings: [String] = []
        var best: (score: Int, value: String)?
        var pos = headerSize
        while pos + 8 <= data.count {
            let type = u16(data, pos)
            let chunkSize = Int(u32(data, pos + 4))
            guard chunkSize >= 8, pos + chunkSize <= data.count else { break }
            switch type {
            case 0x0001:  // 全局 string pool
                if globalStrings.isEmpty {
                    globalStrings = parseStringPool(data, chunkStart: pos)
                }
            case 0x0200:  // package：内部再扫 type chunk
                var inner = pos + Int(u16(data, pos + 2))
                let end = pos + chunkSize
                while inner + 8 <= end, inner + 8 <= data.count {
                    let itype = u16(data, inner)
                    let isize = Int(u32(data, inner + 4))
                    guard isize >= 8, inner + isize <= data.count else { break }
                    if itype == 0x0201 {  // ResTable_type
                        if let hit = stringInTypeChunk(
                            data, chunkStart: inner, typeIdWanted: typeIdWanted,
                            entryWanted: entryWanted, globalStrings: globalStrings) {
                            if best == nil || hit.score > best!.score { best = hit }
                        }
                    }
                    inner += isize
                }
            default:
                break
            }
            pos += chunkSize
        }
        return best?.value
    }
    private static func stringInTypeChunk(
        _ data: Data, chunkStart: Int, typeIdWanted: Int,
        entryWanted: Int, globalStrings: [String]) -> (score: Int, value: String)? {
        guard chunkStart + 20 <= data.count else { return nil }
        let typeId = Int(data[chunkStart + 8])
        guard typeId == typeIdWanted else { return nil }
        let entryCount = Int(u32(data, chunkStart + 12))
        let entriesStart = Int(u32(data, chunkStart + 16))
        guard entryWanted < entryCount else { return nil }
        let headerSize = Int(u16(data, chunkStart + 2))
        let offPos = chunkStart + headerSize + entryWanted * 4
        guard offPos + 4 <= data.count else { return nil }
        let entryOff = u32(data, offPos)
        guard entryOff != 0xFFFFFFFF else { return nil }
        let entry = chunkStart + entriesStart + Int(entryOff)
        guard entry + 8 <= data.count else { return nil }
        let entrySize = Int(u16(data, entry))
        let flags = u16(data, entry + 2)
        guard flags & 0x0001 == 0 else { return nil }  // complex bag 不处理
        let value = entry + entrySize
        guard value + 8 <= data.count else { return nil }
        let dataType = data[value + 3]
        let dataVal = u32(data, value + 4)
        guard dataType == 0x03, globalStrings.indices.contains(Int(dataVal)) else { return nil }
        let text = globalStrings[Int(dataVal)]
        guard !text.isEmpty else { return nil }
        // 配置语言：ResTable_config 在 chunk+20，language 在 config+8（2 字节）
        var score = 1
        let cfg = chunkStart + 20
        if cfg + 12 <= data.count {
            let lang = String(bytes: [data[cfg + 8], data[cfg + 9]], encoding: .ascii) ?? ""
            if lang == "zh" { score = 3 }
            else if data[cfg + 8] == 0 { score = 2 }
        }
        return (score, text)
    }

    // MARK: 小端读取
    private static func u16(_ d: Data, _ off: Int) -> UInt16 {
        guard off >= 0, off + 2 <= d.count else { return 0 }
        return UInt16(d[off]) | (UInt16(d[off + 1]) << 8)
    }
    private static func u32(_ d: Data, _ off: Int) -> UInt32 {
        guard off >= 0, off + 4 <= d.count else { return 0 }
        return UInt32(d[off]) | (UInt32(d[off + 1]) << 8) | (UInt32(d[off + 2]) << 16) | (UInt32(d[off + 3]) << 24)
    }
}
