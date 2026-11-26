import Foundation

/// 一个被识别出的 Adobe 应用。
public struct AppInfo: Sendable, Hashable {
    /// 展示名，如 "Adobe Photoshop 2026"
    public let name: String
    /// bundle 目录名（含 .app），如 "Adobe Photoshop 2026.app"
    public let bundleName: String
    public let url: URL
    public let bundleID: String
    public let version: String

    public init(name: String, bundleName: String, url: URL, bundleID: String, version: String) {
        self.name = name
        self.bundleName = bundleName
        self.url = url
        self.bundleID = bundleID
        self.version = version
    }
}

/// 单个启动图变体（同一画面的某个分辨率/来源）。
public struct SplashVariant: Identifiable, Sendable, Hashable {
    /// png 型：bundle 内目标文件的绝对路径。
    /// dat 型：PS 索引中的资源记录名 + rtype（0=LowRes / 1=HighRes）。
    public enum Kind: Sendable, Hashable {
        case pngFile(path: String)
        case psDat(record: String, rtype: Int)
    }

    public let id: String
    public let label: String
    public let kind: Kind
    /// 目标像素尺寸（新图必须逐像素一致）。
    public let width: Int
    public let height: Int
    /// 原始资源字节数（dat 型 in-place 回写的上限参考）。
    public let byteSize: Int

    public init(id: String, label: String, kind: Kind, width: Int, height: Int, byteSize: Int) {
        self.id = id
        self.label = label
        self.kind = kind
        self.width = width
        self.height = height
        self.byteSize = byteSize
    }
}

/// 一组同画面变体，替换时整组一起处理。
public struct SplashGroup: Identifiable, Sendable, Hashable {
    public let id: String
    /// 应用内标识，如 "SplashBackground"、"pr_splash"。
    public let appName: String
    public let variants: [SplashVariant]
    public let isBeta: Bool
    public let isExtra: Bool

    public init(id: String, appName: String, variants: [SplashVariant], isBeta: Bool, isExtra: Bool) {
        self.id = id
        self.appName = appName
        self.variants = variants
        self.isBeta = isBeta
        self.isExtra = isExtra
    }
}
