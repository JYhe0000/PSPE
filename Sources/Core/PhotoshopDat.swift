import Foundation

/// Photoshop IconResources.idx + PSIcons*.dat 资源容器的解析与回写。
///
/// 格式（详见 ../output/docs/ps-idx-format.md）：
/// idx = 明文头(34B) + 4 个 dat 名槽(128B，尾字节 '\n') + N 条 368B 定长记录。
/// dat[0]=LowRes、dat[1]=HighRes，数据以 "fdra" 魔数开头，其后是零散 PNG blob。
enum PhotoshopDat {
    static let headerString = "Photoshop Icon Resource Index 1.0\n"
    static let slotLength = 128
    static let recordLength = 368
    static let datMagic: [UInt8] = [0x66, 0x64, 0x72, 0x61] // "fdra"

    // 记录内字段偏移（小端 u32）
    static let fWLow = 48, fWHigh = 52, fHLow = 64, fHHigh = 68
    static let fOffLow = 112, fOffLowOld = 136, fOffHigh = 144, fOffHighOld = 168
    static let fSizeLow = 240, fSizeLowOld = 264, fSizeHigh = 272, fSizeHighOld = 296

    enum DatError: Error, CustomStringConvertible {
        case badHeader(String)
        case badSlotName(Int)
        case truncatedRecord(Int)
        case recordNotFound(String)
        case blobNotPNG(record: String, rtype: Int)
        case dimensionMismatch(record: String, rtype: Int, expected: (Int, Int), got: (Int, Int))
        case datMissing(String)
        case blobOutOfRange(record: String, dat: Int, offset: Int, size: Int, datLength: Int)

        var description: String {
            switch self {
            case let .badHeader(h): return "idx 头部不合法: \(h)"
            case let .badSlotName(i): return "dat 名槽 #\(i) 不合法"
            case let .truncatedRecord(i): return "记录 #\(i) 被截断"
            case let .recordNotFound(n): return "未找到资源记录: \(n)"
            case let .blobNotPNG(record, rtype): return "\(record)#\(rtype) 的数据不是 PNG"
            case let .dimensionMismatch(record, rtype, e, g):
                return "\(record)#\(rtype) 尺寸不匹配: 需要 \(e.0)×\(e.1)，得到 \(g.0)×\(g.1)"
            case let .datMissing(n): return "缺少数据文件: \(n)"
            case let .blobOutOfRange(record, dat, off, size, len):
                return "\(record) 的 blob 越界: dat[\(dat)] off=\(off) size=\(size), dat 长度=\(len)"
            }
        }
    }

    // MARK: - 记录

    struct Record {
        var data: [UInt8] // 368 字节

        init(data: [UInt8]) {
            precondition(data.count == recordLength)
            self.data = data
        }

        var name: String {
            let end = data.firstIndex(of: 0) ?? recordLength
            return String(decoding: data[..<end], as: UTF8.self)
        }

        subscript(field: Int) -> UInt32 {
            get {
                let b = data
                return UInt32(b[field]) | UInt32(b[field + 1]) << 8 | UInt32(b[field + 2]) << 16 | UInt32(b[field + 3]) << 24
            }
            set {
                data[field] = UInt8(newValue & 0xFF)
                data[field + 1] = UInt8((newValue >> 8) & 0xFF)
                data[field + 2] = UInt8((newValue >> 16) & 0xFF)
                data[field + 3] = UInt8((newValue >> 24) & 0xFF)
            }
        }

        var wLow: UInt32 { get { self[fWLow] } set { self[fWLow] = newValue } }
        var wHigh: UInt32 { get { self[fWHigh] } set { self[fWHigh] = newValue } }
        var hLow: UInt32 { get { self[fHLow] } set { self[fHLow] = newValue } }
        var hHigh: UInt32 { get { self[fHHigh] } set { self[fHHigh] = newValue } }
        var offLow: UInt32 { get { self[fOffLow] } set { self[fOffLow] = newValue } }
        var offHigh: UInt32 { get { self[fOffHigh] } set { self[fOffHigh] = newValue } }
        var sizeLow: UInt32 { get { self[fSizeLow] } set { self[fSizeLow] = newValue } }
        var sizeHigh: UInt32 { get { self[fSizeHigh] } set { self[fSizeHigh] = newValue } }

        func dims(rtype: Int) -> (Int, Int)? {
            switch rtype {
            case 0: return offLow > 0 && wLow > 0 ? (Int(wLow), Int(hLow)) : nil
            case 1: return offHigh > 0 && wHigh > 0 ? (Int(wHigh), Int(hHigh)) : nil
            default: return nil
            }
        }

        func position(rtype: Int) -> (offset: Int, size: Int)? {
            switch rtype {
            case 0: return offLow > 0 ? (Int(offLow), Int(sizeLow)) : nil
            case 1: return offHigh > 0 ? (Int(offHigh), Int(sizeHigh)) : nil
            default: return nil
            }
        }
    }

    // MARK: - 索引

    struct Index {
        /// 原始 idx 文件的完整字节（重写时在此之上打补丁，未知字段原样保留）。
        var raw: [UInt8]
        var datNames: [String]
        var records: [Record]

        var resourcesDir: URL

        func record(named: String) -> Record? {
            records.first { $0.name == named }
        }

        func recordIndex(named: String) -> Int? {
            records.firstIndex { $0.name == named }
        }

        func datURL(_ datIndex: Int) -> URL {
            resourcesDir.appendingPathComponent(datNames[datIndex])
        }

        var idxURL: URL { resourcesDir.appendingPathComponent("IconResources.idx") }

        /// 记录字段在原始 idx 文件中的字节位置。
        func byteOffset(recordIndex: Int, field: Int) -> Int {
            headerAndSlotsLength + recordIndex * recordLength + field
        }

        var headerAndSlotsLength: Int { headerString.utf8.count + 4 * slotLength }
    }

    // MARK: - 读取

    static func resourcesDir(inAppBundle appURL: URL) -> URL {
        appURL.appendingPathComponent("Contents/Resources")
    }

    static func readIndex(inAppBundle appURL: URL) throws -> Index {
        try readIndex(resourcesDir: resourcesDir(inAppBundle: appURL))
    }

    static func readIndex(resourcesDir: URL) throws -> Index {
        let idxURL = resourcesDir.appendingPathComponent("IconResources.idx")
        let raw = try Array(FileHandle(forReadingFrom: idxURL).readToEnd() ?? Data())
        guard raw.count >= headerString.utf8.count,
              String(decoding: raw[..<headerString.utf8.count], as: UTF8.self) == headerString
        else { throw DatError.badHeader(String(decoding: raw.prefix(64), as: UTF8.self)) }

        var datNames: [String] = []
        var pos = headerString.utf8.count
        for i in 0..<4 {
            guard raw.count >= pos + slotLength else { throw DatError.badSlotName(i) }
            let slot = raw[pos..<(pos + slotLength)]
            guard slot.last == 0x0A else { throw DatError.badSlotName(i) }
            let nameEnd = slot.firstIndex(of: 0) ?? slotLength - 1
            datNames.append(String(decoding: slot[..<nameEnd], as: UTF8.self))
            pos += slotLength
        }

        let bodyLen = raw.count - pos
        guard bodyLen % recordLength == 0 else {
            throw DatError.truncatedRecord(bodyLen / recordLength)
        }
        var records: [Record] = []
        records.reserveCapacity(bodyLen / recordLength)
        for i in 0..<(bodyLen / recordLength) {
            let start = pos + i * recordLength
            records.append(Record(data: Array(raw[start..<(start + recordLength)])))
        }
        return Index(raw: raw, datNames: datNames, records: records, resourcesDir: resourcesDir)
    }

    static func readBlob(index: Index, record: Record, rtype: Int) throws -> Data {
        guard let (offset, size) = record.position(rtype: rtype) else {
            throw DatError.blobNotPNG(record: record.name, rtype: rtype)
        }
        let datIndex = rtype
        guard datIndex < index.datNames.count else { throw DatError.datMissing("rtype \(rtype)") }
        let url = index.datURL(datIndex)
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let length = try file.seekToEnd()
        guard size >= 8, UInt64(offset + size) <= length else {
            throw DatError.blobOutOfRange(record: record.name, dat: datIndex, offset: offset, size: size, datLength: Int(clamping: length))
        }
        try file.seek(toOffset: UInt64(offset))
        guard let data = try file.read(upToCount: size), data.count == size else {
            throw DatError.blobOutOfRange(record: record.name, dat: datIndex, offset: offset, size: size, datLength: Int(clamping: try file.seekToEnd()))
        }
        return data
    }

    // MARK: - 回写计划

    struct Replacement {
        let recordIndex: Int
        let rtype: Int
        let png: Data
    }

    /// 一条 dat 内的原地补丁（在既有字节范围内替换）。
    struct DatSplice {
        let range: Range<Int>
        let bytes: Data
    }

    struct RecordPatch {
        let recordIndex: Int
        let field: Int
        let value: UInt32
    }

    struct WritePlan {
        var splices: [Int: [DatSplice]] = [:]      // datIndex -> 原地补丁（含 IEND 后补零）
        var appends: [Int: [Data]] = [:]           // datIndex -> 追加到文件尾的 blob
        var recordPatches: [RecordPatch] = []
        var applied: [String] = []                 // 人类可读的执行摘要
    }

    /// 生成回写计划：能塞下就原地替换（idx 不动），塞不下就追加到 dat 尾部并更新记录的 off/size。
    static func planWrite(index: Index, replacements: [Replacement]) throws -> WritePlan {
        var plan = WritePlan()

        // dat 当前长度（追加偏移的起点），含同计划内已追加的量
        var datLengths: [Int: Int] = [:]
        for di in [0, 1] where di < index.datNames.count {
            let attr = try FileManager.default.attributesOfItem(atPath: index.datURL(di).path)
            datLengths[di] = (attr[.size] as? NSNumber)?.intValue ?? 0
        }

        for r in replacements {
            let record = index.records[r.recordIndex]
            guard let (offset, size) = record.position(rtype: r.rtype) else {
                throw DatError.blobNotPNG(record: record.name, rtype: r.rtype)
            }
            guard let dims = PngUtil.dims(from: r.png), let expected = record.dims(rtype: r.rtype) else {
                throw DatError.blobNotPNG(record: record.name, rtype: r.rtype)
            }
            guard (dims.w, dims.h) == expected else {
                throw DatError.dimensionMismatch(
                    record: record.name, rtype: r.rtype,
                    expected: expected, got: (dims.w, dims.h)
                )
            }
            let di = r.rtype
            guard di < index.datNames.count else { throw DatError.datMissing(index.datNames[safe: di] ?? "?") }

            if r.png.count <= size {
                // 原地：新 PNG + 补零到原大小；idx 与 dat 总长均不变
                var bytes = r.png
                bytes.append(Data(count: size - r.png.count))
                plan.splices[di, default: []].append(DatSplice(range: offset..<(offset + size), bytes: bytes))
                plan.applied.append("\(record.name)#\(di)：原地替换（\(size)B 槽位，新 PNG \(r.png.count)B）")
            } else {
                // 追加：blob 放到 dat 尾部，记录更新 off/size；其他记录与未知字段不受影响
                let newOff = datLengths[di] ?? 0
                datLengths[di] = newOff + r.png.count
                plan.appends[di, default: []].append(r.png)
                plan.recordPatches.append(RecordPatch(
                    recordIndex: r.recordIndex,
                    field: r.rtype == 0 ? fOffLow : fOffHigh,
                    value: UInt32(newOff)
                ))
                plan.recordPatches.append(RecordPatch(
                    recordIndex: r.recordIndex,
                    field: r.rtype == 0 ? fSizeLow : fSizeHigh,
                    value: UInt32(r.png.count)
                ))
                plan.applied.append("\(record.name)#\(di)：追加到 dat 尾部 off=\(newOff)（新 PNG \(r.png.count)B > 原 \(size)B）")
            }
        }
        return plan
    }

    /// 把计划应用到 staging 目录：生成补丁后的 idx / dat 副本，供提权拷入 bundle。
    /// 返回 staging 内的文件列表（与 bundle 内目标路径一一对应）。
    static func applyPlan(index: Index, plan: WritePlan, stagingDir: URL) throws -> [(staged: URL, target: URL)] {
        let fm = FileManager.default
        try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        var outputs: [(URL, URL)] = []

        // dat 文件：每个涉及的 dat 只处理一次（原地补丁 + 追加可共存）
        let datIndices = Set(plan.splices.keys).union(plan.appends.keys)
        for di in datIndices.sorted() {
            var bytes = try Array(FileHandle(forReadingFrom: index.datURL(di)).readToEnd() ?? Data())
            for splice in plan.splices[di] ?? [] {
                guard splice.range.upperBound <= bytes.count else {
                    throw DatError.blobOutOfRange(
                        record: "?", dat: di, offset: splice.range.lowerBound,
                        size: splice.range.count, datLength: bytes.count
                    )
                }
                bytes.replaceSubrange(splice.range, with: Array(splice.bytes))
            }
            for blob in plan.appends[di] ?? [] { bytes.append(contentsOf: Array(blob)) }
            let staged = stagingDir.appendingPathComponent(index.datNames[di])
            try Data(bytes).write(to: staged)
            outputs.append((staged, index.datURL(di)))
        }

        // idx：仅当记录字段有改动时输出
        if !plan.recordPatches.isEmpty {
            var raw = index.raw
            for patch in plan.recordPatches {
                let pos = index.byteOffset(recordIndex: patch.recordIndex, field: patch.field)
                let v = patch.value
                raw[pos] = UInt8(v & 0xFF)
                raw[pos + 1] = UInt8((v >> 8) & 0xFF)
                raw[pos + 2] = UInt8((v >> 16) & 0xFF)
                raw[pos + 3] = UInt8((v >> 24) & 0xFF)
            }
            let staged = stagingDir.appendingPathComponent("IconResources.idx")
            try Data(raw).write(to: staged)
            outputs.append((staged, index.idxURL))
        }
        return outputs
    }
}

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
