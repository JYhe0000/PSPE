import Foundation
import CoreGraphics
import ImageIO
@testable import Core

/// 测试辅助：在临时目录里造完整的假 .app，全程不触碰 /Applications 下的真实 Adobe 软件。
enum FakeApp {
    struct Layout {
        var bundleID: String
        var name: String
        var version: String
        /// `Contents/Resources` 下的文件：相对路径 → 内容。
        var resources: [String: Data]
        /// 可执行文件名（默认与 bundle 同名）。
        var executable: String?

        static func premiere(splashSize: Int = 600) -> Layout {
            Layout(
                bundleID: "com.adobe.PremierePro.pspe-selftest", name: "Adobe Premiere Pro 2026", version: "27.0",
                resources: [
                    "png/pr_splash.png": TestImage.makePNG(width: 766, height: 516),
                    "png/pr_splash@2x.png": TestImage.makePNG(width: 1532, height: 1032),
                    "png/pr_splash@3to2x.png": TestImage.makePNG(width: 1149, height: 774),
                    "png/pr_beta_splash.png": TestImage.makePNG(width: 766, height: 516),
                    // 图标类小图，应被尺寸过滤忽略
                    "png/splash_icon.png": TestImage.makePNG(width: 16, height: 16),
                    // 非 splash 命名的 png，不应被纳入
                    "png/other.png": TestImage.makePNG(width: 766, height: 516),
                ],
                executable: nil
            )
        }

        /// Photoshop 风格：IconResources.idx + PSIcons*.dat。
        /// - Parameter slotLow: SplashBackground 低清槽位大小（决定原地/追加路径）
        static func photoshop(lowSlot: Int = 200_000, highSlot: Int = 200_000, includeExtras: Bool = true) -> Layout {
            var records: [[UInt8]] = []
            var lowDat: [UInt8] = PhotoshopDat.datMagic
            var highDat: [UInt8] = PhotoshopDat.datMagic

            func add(_ name: String, low: (Data, Int)?, high: (Data, Int)?) {
                var rec = [UInt8](repeating: 0, count: PhotoshopDat.recordLength)
                let n = Array(name.utf8)
                rec.replaceSubrange(0..<n.count, with: n)
                if let (png, slot) = low {
                    let off = UInt32(lowDat.count)
                    rec.replaceSubrange(PhotoshopDat.fWLow..<(PhotoshopDat.fWLow + 4), with: le32(UInt32(PngUtil.dims(from: png)!.w)))
                    rec.replaceSubrange(PhotoshopDat.fHLow..<(PhotoshopDat.fHLow + 4), with: le32(UInt32(PngUtil.dims(from: png)!.h)))
                    rec.replaceSubrange(PhotoshopDat.fOffLow..<(PhotoshopDat.fOffLow + 4), with: le32(off))
                    rec.replaceSubrange(PhotoshopDat.fSizeLow..<(PhotoshopDat.fSizeLow + 4), with: le32(UInt32(slot)))
                    lowDat += Array(png) + [UInt8](repeating: 0, count: max(0, slot - png.count))
                }
                if let (png, slot) = high {
                    let off = UInt32(highDat.count)
                    rec.replaceSubrange(PhotoshopDat.fWHigh..<(PhotoshopDat.fWHigh + 4), with: le32(UInt32(PngUtil.dims(from: png)!.w)))
                    rec.replaceSubrange(PhotoshopDat.fHHigh..<(PhotoshopDat.fHHigh + 4), with: le32(UInt32(PngUtil.dims(from: png)!.h)))
                    rec.replaceSubrange(PhotoshopDat.fOffHigh..<(PhotoshopDat.fOffHigh + 4), with: le32(off))
                    rec.replaceSubrange(PhotoshopDat.fSizeHigh..<(PhotoshopDat.fSizeHigh + 4), with: le32(UInt32(slot)))
                    highDat += Array(png) + [UInt8](repeating: 0, count: max(0, slot - png.count))
                }
                records.append(rec)
            }

            let filler = TestImage.makePNG(width: 32, height: 32)
            // 前置的其他资源，确保偏移不是 0、且周围有不能被破坏的数据
            for i in 0..<3 {
                add("SomeIcon\(i)", low: (filler, filler.count), high: (filler, filler.count))
            }
            let splash1x = TestImage.makePNG(width: 766, height: 516)
            let splash2x = TestImage.makePNG(width: 1532, height: 1032)
            add("SplashBackground", low: (splash1x, lowSlot), high: (splash2x, highSlot))
            if includeExtras {
                add("StaticImageSplash", low: nil, high: (TestImage.makePNG(width: 1548, height: 873), 50_000))
                add("BetaSplash", low: nil, high: (TestImage.makePNG(width: 1500, height: 666), 60_000))
            }
            // 后置资源
            add("AnotherIcon", low: (filler, filler.count), high: (filler, filler.count))

            var idx = Array(PhotoshopDat.headerString.utf8)
            for dat in ["PSIconsLowRes.dat", "PSIconsHighRes.dat", "PSIconsXLowRes.dat", "PSIconsXHighRes.dat"] {
                var slot = [UInt8](repeating: 0, count: PhotoshopDat.slotLength)
                let n = Array(dat.utf8)
                slot.replaceSubrange(0..<n.count, with: n)
                slot[PhotoshopDat.slotLength - 1] = 0x0A
                idx += slot
            }
            for r in records { idx += r }

            return Layout(
                bundleID: "com.adobe.Photoshop.pspe-selftest", name: "Adobe Photoshop 2026", version: "27.0",
                resources: [
                    "IconResources.idx": Data(idx),
                    "PSIconsLowRes.dat": Data(lowDat),
                    "PSIconsHighRes.dat": Data(highDat),
                    "PSIconsXLowRes.dat": Data(PhotoshopDat.datMagic),
                    "PSIconsXHighRes.dat": Data(PhotoshopDat.datMagic),
                ],
                executable: nil
            )
        }

        /// 没有 splash 资源的应用（如 Adobe Creative Cloud）。
        static func noSplash() -> Layout {
            Layout(bundleID: "com.adobe.CCXL", name: "Adobe Creative Cloud", version: "6.0", resources: [:], executable: nil)
        }
    }

    private static func le32(_ v: UInt32) -> [UInt8] {
        [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 24) & 0xFF)]
    }

    struct Built {
        let root: URL          // 模拟的 Applications 目录
        let app: AppInfo
        let appURL: URL
        /// 创建时各资源的原始内容，用于断言"未被破坏"。
        let originals: [String: Data]

        func resource(_ rel: String) -> URL {
            appURL.appendingPathComponent("Contents/Resources/\(rel)")
        }
        func current(_ rel: String) throws -> Data {
            try Data(contentsOf: resource(rel))
        }
    }

    /// 在临时目录下创建 `<root>/<Vendor>/<Name>.app`（模拟 Adobe 的厂商子目录布局）并签名。
    static func build(_ layout: Layout, file: String = #filePath, line: UInt = #line) throws -> Built {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("pspe-fakeapps-\(UUID().uuidString)", isDirectory: true)
        let vendor = root.appendingPathComponent(layout.name, isDirectory: true)
        let appURL = vendor.appendingPathComponent("\(layout.name).app", isDirectory: true)
        let contents = appURL.appendingPathComponent("Contents", isDirectory: true)
        let macos = contents.appendingPathComponent("MacOS", isDirectory: true)
        let resources = contents.appendingPathComponent("Resources", isDirectory: true)
        try FileManager.default.createDirectory(at: macos, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)

        // 最小可执行文件：空文件也能被 ad-hoc 签名，但需要一个 Mach-O 才算合法 bundle；
        // 这里拷贝系统自带的小工具作为占位可执行文件。
        let exeName = layout.executable ?? layout.name
        try FileManager.default.copyItem(
            at: URL(fileURLWithPath: "/usr/bin/true"),
            to: macos.appendingPathComponent(exeName)
        )

        var originals: [String: Data] = [:]
        for (rel, data) in layout.resources {
            let url = resources.appendingPathComponent(rel)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try data.write(to: url)
            originals[rel] = data
        }

        let plist: [String: Any] = [
            "CFBundleExecutable": exeName,
            "CFBundleIdentifier": layout.bundleID,
            "CFBundleName": layout.name,
            "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": layout.version,
        ]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))

        try Privilege.run("codesign --force --sign - \(Privilege.shellQuote(appURL.path))")

        guard let info = AppDiscovery.readAppInfo(at: appURL) else {
            throw TestFailure(message: "无法读取假 app 的 Info.plist", file: "\(file)", line: line)
        }
        return Built(root: root, app: info, appURL: appURL, originals: originals)
    }

    static func remove(_ built: Built) {
        try? FileManager.default.removeItem(at: built.root)
    }
}
