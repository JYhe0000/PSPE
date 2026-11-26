import Foundation
import CoreGraphics
import ImageIO
@testable import Core

func testImageFit() {
    runCase("cover 裁切输出精确尺寸") {
        let srcDir = FileManager.default.temporaryDirectory.appendingPathComponent("pspe-fit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: srcDir) }

        let src = srcDir.appendingPathComponent("src.png")
        try TestImage.makePNG(width: 500, height: 300).write(to: src) // 5:3 → 裁到 3:2

        let out = srcDir.appendingPathComponent("out.png")
        let bytes = try ImageFit.coverCropPNG(sourceURL: src, width: 766, height: 516, outURL: out)
        check(bytes > 0, "输出字节数应大于 0")

        let dims = PngUtil.dims(ofFile: out)
        checkEqual(dims?.w, 766, "输出宽度")
        checkEqual(dims?.h, 516, "输出高度")

        // 放大方向：小图 → 大目标
        let up = srcDir.appendingPathComponent("up.png")
        try TestImage.makePNG(width: 100, height: 100).write(to: src)
        try ImageFit.coverCropPNG(sourceURL: src, width: 1532, height: 1032, outURL: up)
        checkEqual(PngUtil.dims(ofFile: up)?.w, 1532, "放大后宽度")
        checkEqual(PngUtil.dims(ofFile: up)?.h, 1032, "放大后高度")
    }

    runCase("PNG 尺寸解析") {
        let png = TestImage.makePNG(width: 123, height: 45)
        checkEqual(PngUtil.dims(from: png)?.w, 123, "解析宽度")
        checkEqual(PngUtil.dims(from: png)?.h, 45, "解析高度")
        check(PngUtil.dims(from: Data("not a png".utf8)) == nil, "非 PNG 应返回 nil")
    }
}
