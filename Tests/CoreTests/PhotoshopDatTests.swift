import Foundation
import CoreGraphics
import ImageIO
@testable import Core

/// 本机 Photoshop 2026 的 Resources 目录（不存在则跳过真实文件用例）。
private let psResources = URL(fileURLWithPath: "/Applications/Adobe Photoshop 2026/Adobe Photoshop 2026.app/Contents/Resources")

private var psResourcesAvailable: Bool {
    FileManager.default.fileExists(atPath: psResources.appendingPathComponent("IconResources.idx").path)
}


/// 构造合法的 4 个 dat 名槽（128B/个，末字节为 '\n'）。
private func syntheticSlots() -> [UInt8] {
    let names = ["PSIconsLowRes.dat", "PSIconsHighRes.dat", "PSIconsXLowRes.dat", "PSIconsXHighRes.dat"]
    var out: [UInt8] = []
    for name in names {
        var slot = [UInt8](repeating: 0, count: PhotoshopDat.slotLength)
        let bytes = Array(name.utf8)
        slot.replaceSubrange(0..<bytes.count, with: bytes)
        slot[PhotoshopDat.slotLength - 1] = 0x0A
        out += slot
    }
    return out
}

func testPhotoshopDat() {
    runCase("解析本机真实 IconResources.idx") {
        guard psResourcesAvailable else {
            print("  ⏭  本机无 Photoshop 2026，跳过")
            return
        }
        let index = try PhotoshopDat.readIndex(resourcesDir: psResources)
        checkEqual(index.datNames, [
            "PSIconsLowRes.dat", "PSIconsHighRes.dat", "PSIconsXLowRes.dat", "PSIconsXHighRes.dat",
        ], "dat 名槽")
        // 885586 = 34 + 512 + 2405*368
        checkEqual(index.records.count, 2405, "记录数")

        let rec = try require(index.record(named: "SplashBackground"), "缺少 SplashBackground 记录")
        checkEqual(rec.wLow, 766, "低清宽")
        checkEqual(rec.hLow, 516, "低清高")
        checkEqual(rec.wHigh, 1532, "高清宽")
        checkEqual(rec.hHigh, 1032, "高清高")
        // 已替换的启动图字节数可能变化，原地写入也可能留下槽位填充。
        for (rtype, width, height) in [(0, rec.wLow, rec.hLow), (1, rec.wHigh, rec.hHigh)] {
            let blob = try PhotoshopDat.readBlob(index: index, record: rec, rtype: rtype)
            checkEqual(Array(blob.prefix(8)), PngUtil.signature, "rtype \(rtype) PNG 魔数")
            let source = try require(CGImageSourceCreateWithData(blob as CFData, nil), "无法读取 rtype \(rtype) PNG")
            let image = try require(CGImageSourceCreateImageAtIndex(source, 0, nil), "无法解码 rtype \(rtype) PNG")
            checkEqual(image.width, Int(width), "rtype \(rtype) PNG 宽度应与索引一致")
            checkEqual(image.height, Int(height), "rtype \(rtype) PNG 高度应与索引一致")
        }
    }

    runCase("合成索引：原地替换与尾部追加") {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pspe-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let png1x = TestImage.makePNG(width: 8, height: 6)
        let png2x = TestImage.makePNG(width: 16, height: 12)
        let slot1 = 390_260 // 槽位远大于 8x6 PNG → 应走原地
        let slot2 = 12      // 槽位远小于 16x12 PNG → 应走追加

        var rec = PhotoshopDat.Record(data: [UInt8](repeating: 0, count: PhotoshopDat.recordLength))
        let name = Array("FakeSplash".utf8)
        rec.data.replaceSubrange(0..<name.count, with: name)
        rec[PhotoshopDat.fWLow] = 8
        rec[PhotoshopDat.fHLow] = 6
        rec[PhotoshopDat.fWHigh] = 16
        rec[PhotoshopDat.fHHigh] = 12
        rec[PhotoshopDat.fOffLow] = 4          // fdra 魔数后紧跟 blob
        rec[PhotoshopDat.fSizeLow] = UInt32(slot1)
        rec[PhotoshopDat.fOffHigh] = 4 + UInt32(slot1)
        rec[PhotoshopDat.fSizeHigh] = UInt32(slot2)

        var idxRaw = PhotoshopDat.headerString.utf8.map { $0 }
        idxRaw += syntheticSlots()
        idxRaw += rec.data

        let lowRes = PhotoshopDat.datMagic + [UInt8](repeating: 0xAB, count: slot1)
        let highRes = PhotoshopDat.datMagic + [UInt8](repeating: 0xCD, count: slot2)
        try Data(idxRaw).write(to: dir.appendingPathComponent("IconResources.idx"))
        try Data(lowRes).write(to: dir.appendingPathComponent("PSIconsLowRes.dat"))
        try Data(highRes).write(to: dir.appendingPathComponent("PSIconsHighRes.dat"))

        let index = try PhotoshopDat.readIndex(resourcesDir: dir)
        let plan = try PhotoshopDat.planWrite(index: index, replacements: [
            .init(recordIndex: 0, rtype: 0, png: png1x),
            .init(recordIndex: 0, rtype: 1, png: png2x),
        ])

        // 路径判定
        checkEqual(plan.splices[0]?.count, 1, "低清应原地替换")
        check(plan.appends[0] == nil, "低清不应追加")
        check(plan.splices[1] == nil, "高清不应原地替换")
        checkEqual(plan.appends[1]?.count, 1, "高清应追加")
        // 追加偏移 = 原文件长度
        let appendOff = plan.recordPatches.first { $0.field == PhotoshopDat.fOffHigh }
        checkEqual(appendOff?.value, UInt32(highRes.count), "追加偏移")

        // 应用到 staging
        let staging = dir.appendingPathComponent("staging")
        let outputs = try PhotoshopDat.applyPlan(index: index, plan: plan, stagingDir: staging)
        checkEqual(outputs.count, 3, "应输出两个 dat + 因追加而改动的 idx")
        check(FileManager.default.fileExists(atPath: staging.appendingPathComponent("IconResources.idx").path),
              "追加路径必须同步写回 idx")

        let newLow = try Data(contentsOf: staging.appendingPathComponent("PSIconsLowRes.dat"))
        checkEqual(newLow.count, lowRes.count, "原地路径 dat 总长不变")
        checkEqual(Array(newLow[4..<(4 + png1x.count)]), Array(png1x), "新 PNG 已写入槽位")
        // 补零段
        checkEqual(Array(newLow[(4 + png1x.count)..<(4 + slot1)]),
                   [UInt8](repeating: 0, count: slot1 - png1x.count), "槽位尾部补零")

        let newHigh = try Data(contentsOf: staging.appendingPathComponent("PSIconsHighRes.dat"))
        checkEqual(newHigh.count, highRes.count + png2x.count, "追加后 dat 长度")
        checkEqual(Array(newHigh[highRes.count...]), Array(png2x), "追加的 PNG 内容")
    }

    runCase("尺寸不匹配时报错") {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pspe-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        var rec = PhotoshopDat.Record(data: [UInt8](repeating: 0, count: PhotoshopDat.recordLength))
        let name = Array("FakeSplash".utf8)
        rec.data.replaceSubrange(0..<name.count, with: name)
        rec[PhotoshopDat.fWLow] = 100
        rec[PhotoshopDat.fHLow] = 50
        rec[PhotoshopDat.fOffLow] = 4
        rec[PhotoshopDat.fSizeLow] = 1_000_000
        var idxRaw = PhotoshopDat.headerString.utf8.map { $0 }
        idxRaw += syntheticSlots()
        idxRaw += rec.data
        try Data(idxRaw).write(to: dir.appendingPathComponent("IconResources.idx"))
        try Data(PhotoshopDat.datMagic + [UInt8](repeating: 0, count: 1_000_000))
            .write(to: dir.appendingPathComponent("PSIconsLowRes.dat"))

        let index = try PhotoshopDat.readIndex(resourcesDir: dir)
        checkThrows("尺寸不匹配必须拒绝") {
            _ = try PhotoshopDat.planWrite(index: index, replacements: [
                .init(recordIndex: 0, rtype: 0, png: TestImage.makePNG(width: 120, height: 60)),
            ])
        }
    }
}
