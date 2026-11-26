import Foundation

/// 纯 Foundation 的 PNG 头部工具（不解码像素）。
public enum PngUtil {
    public static let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]

    /// 是否为合法 PNG（魔数 + IHDR 完整）。
    public static func isPNG(_ data: Data) -> Bool {
        data.count >= 33 && dims(from: data) != nil
    }

    /// 从 PNG 字节中解析 IHDR 宽高。
    public static func dims(from data: Data) -> (w: Int, h: Int)? {
        let bytes = [UInt8](data.prefix(33))
        guard bytes.count >= 33, Array(bytes[0..<8]) == signature else { return nil }
        // IHDR 块：8(签名) 4(长度) 4("IHDR") 4(宽,大端) 4(高,大端)
        guard bytes[12] == 0x49, bytes[13] == 0x48, bytes[14] == 0x44, bytes[15] == 0x52 else { return nil }
        func be32(_ offset: Int) -> Int {
            Int(bytes[offset]) << 24 | Int(bytes[offset + 1]) << 16 | Int(bytes[offset + 2]) << 8 | Int(bytes[offset + 3])
        }
        let w = be32(16), h = be32(20)
        guard w > 0, h > 0 else { return nil }
        return (w, h)
    }

    public static func dims(ofFile url: URL) -> (w: Int, h: Int)? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return dims(from: data)
    }
}
