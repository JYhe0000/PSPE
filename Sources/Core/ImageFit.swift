import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// 把用户图片适配成指定像素尺寸的 PNG（center-crop cover）。
public enum ImageFit {
    public enum ImageError: Error, CustomStringConvertible {
        case cannotDecode
        case cannotCreateContext
        case encodeFailed

        public var description: String {
            switch self {
            case .cannotDecode: return "无法解码输入图片"
            case .cannotCreateContext: return "无法创建绘图上下文"
            case .encodeFailed: return "PNG 编码失败"
            }
        }
    }

    /// 解码 → cover 裁切缩放到 (w,h) → PNG 写入 outURL，返回输出字节数。
    @discardableResult
    public static func coverCropPNG(sourceURL: URL, width: Int, height: Int, outURL: URL) throws -> Int {
        guard let src = CGImageSourceCreateWithURL(sourceURL as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(src, 0, [
                  kCGImageSourceShouldCache: false,
                  kCGImageSourceShouldAllowFloat: false,
              ] as CFDictionary)
        else { throw ImageError.cannotDecode }

        guard let ctx = CGContext(
            data: nil,
            width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { throw ImageError.cannotCreateContext }

        ctx.interpolationQuality = .high
        // cover：等比放大到完全覆盖目标，居中裁切
        let sw = CGFloat(image.width), sh = CGFloat(image.height)
        let scale = max(CGFloat(width) / sw, CGFloat(height) / sh)
        let scaledW = sw * scale, scaledH = sh * scale
        let dx = (CGFloat(width) - scaledW) / 2
        let dy = (CGFloat(height) - scaledH) / 2
        ctx.draw(image, in: CGRect(x: dx, y: dy, width: scaledW, height: scaledH))

        guard let outImage = ctx.makeImage() else { throw ImageError.encodeFailed }

        try? FileManager.default.removeItem(at: outURL)
        guard let dest = CGImageDestinationCreateWithURL(outURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw ImageError.encodeFailed
        }
        CGImageDestinationAddImage(dest, outImage, nil)
        guard CGImageDestinationFinalize(dest) else { throw ImageError.encodeFailed }

        let size = (try? FileManager.default.attributesOfItem(atPath: outURL.path)[.size] as? Int) ?? 0
        return size
    }
}
