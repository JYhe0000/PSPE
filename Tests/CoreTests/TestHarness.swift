import Foundation
import CoreGraphics
import ImageIO

/// 极简测试框架：CLT-only 环境没有 XCTest，用独立可执行文件跑断言。
var gChecks = 0
var gFailures = 0

struct TestFailure: Error, CustomStringConvertible {
    let message: String
    let file: String
    let line: UInt
    var description: String { "\(message)（\(file):\(line)）" }
}

func check(
    _ condition: Bool,
    _ message: String = "断言失败",
    file: StaticString = #filePath,
    line: UInt = #line
) {
    gChecks += 1
    if !condition {
        gFailures += 1
        print("  ❌ \(message)（\(file):\(line)）")
    }
}

func checkEqual<T: Equatable>(
    _ lhs: T,
    _ rhs: T,
    _ message: String = "",
    file: StaticString = #filePath,
    line: UInt = #line
) {
    check(lhs == rhs, message.isEmpty ? "期望 \(rhs)，实际 \(lhs)" : "\(message)：期望 \(rhs)，实际 \(lhs)", file: file, line: line)
}

func require<T>(
    _ value: T?,
    _ message: String,
    file: StaticString = #filePath,
    line: UInt = #line
) throws -> T {
    guard let value else {
        throw TestFailure(message: message, file: "\(file)", line: line)
    }
    return value
}

func checkThrows(
    _ message: String,
    file: StaticString = #filePath,
    line: UInt = #line,
    _ body: () throws -> Void
) {
    do {
        try body()
        check(false, "\(message)：没有抛出错误", file: file, line: line)
    } catch {
        gChecks += 1
    }
}

func runCase(_ name: String, _ body: () throws -> Void) {
    print("▶︎ \(name)")
    let before = gFailures
    do {
        try body()
    } catch {
        gFailures += 1
        print("  ❌ 抛出错误: \(error)")
    }
    if gFailures == before { print("  ✅ 通过") }
}

func finish() -> Never {
    print("")
    if gFailures == 0 {
        print("全部通过：\(gChecks) 项断言")
        exit(0)
    } else {
        print("失败：\(gFailures) / \(gChecks) 项断言")
        exit(1)
    }
}

/// 测试辅助：用 CoreGraphics 生成指定尺寸的纯色 PNG。
enum TestImage {
    static func makePNG(width: Int, height: Int) -> Data {
        guard let ctx = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { fatalError("无法创建上下文") }
        ctx.setFillColor(CGColor(red: 0.2, green: 0.6, blue: 0.9, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let img = ctx.makeImage(), let data = CFDataCreateMutable(nil, 0),
              let dest = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)
        else { fatalError("无法编码 PNG") }
        CGImageDestinationAddImage(dest, img, nil)
        guard CGImageDestinationFinalize(dest) else { fatalError("无法完成 PNG") }
        return data as Data
    }

    /// 带渐变图案的 PNG：每个像素都不同，保证与纯色图、以及不同尺寸之间字节必然不同。
    /// 用于需要断言"替换后内容确实变了"的用例。
    static func makePatternPNG(width: Int, height: Int, seed: UInt8 = 0) -> Data {
        guard let ctx = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { fatalError("无法创建上下文") }
        let buf = ctx.data!.assumingMemoryBound(to: UInt8.self)
        let w = width, h = height
        let s = Int(seed)
        for y in 0..<h {
            for x in 0..<w {
                let i = (y * w + x) * 4
                let r = (x * 255 / max(1, w - 1) + s) & 0xFF
                let g = (y * 255 / max(1, h - 1) - s) & 0xFF
                let b = ((x ^ y) + s * 3) & 0xFF
                buf[i] = UInt8(r)
                buf[i + 1] = UInt8(g)
                buf[i + 2] = UInt8(b)
                buf[i + 3] = 255
            }
        }
        guard let img = ctx.makeImage(), let data = CFDataCreateMutable(nil, 0),
              let dest = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)
        else { fatalError("无法编码 PNG") }
        CGImageDestinationAddImage(dest, img, nil)
        guard CGImageDestinationFinalize(dest) else { fatalError("无法完成 PNG") }
        return data as Data
    }
}
