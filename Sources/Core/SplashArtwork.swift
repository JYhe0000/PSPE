import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum SplashArtwork {
    enum ArtworkError: LocalizedError {
        case invalidImage
        case dimensionsChanged
        case encodingFailed

        var errorDescription: String? {
            switch self {
            case .invalidImage: return "无法解码当前启动图。"
            case .dimensionsChanged: return "启动图尺寸已变化，请重新扫描应用。"
            case .encodingFailed: return "无法生成 PNG 模板。"
            }
        }
    }

    /// 读取当前启动图并导出为独立 PNG，保留像素尺寸和透明度。
    public static func templatePNG(for variant: SplashVariant, in app: AppInfo) throws -> Data {
        let data: Data
        switch variant.kind {
        case let .pngFile(path):
            data = try Data(contentsOf: URL(fileURLWithPath: path))
        case let .psDat(name, rtype):
            let index = try PhotoshopDat.readIndex(inAppBundle: app.url)
            guard let record = index.record(named: name) else {
                throw PhotoshopDat.DatError.recordNotFound(name)
            }
            data = try PhotoshopDat.readBlob(index: index, record: record, rtype: rtype)
        }

        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw ArtworkError.invalidImage
        }
        guard image.width == variant.width, image.height == variant.height else {
            throw ArtworkError.dimensionsChanged
        }

        // 重新编码，去除 Photoshop 原地替换时留在 PNG 之后的槽位填充。
        let png = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil) else {
            throw ArtworkError.encodingFailed
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw ArtworkError.encodingFailed }
        return png as Data
    }
}
