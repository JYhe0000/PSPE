import Foundation

/// 按应用 profile 定位启动图资源。
public enum SplashLocator {
    public enum LocatorError: Error, CustomStringConvertible {
        case noSplashFound(AppInfo)

        public var description: String {
            switch self {
            case let .noSplashFound(app): return "在 \(app.name) 中未找到启动图资源"
            }
        }
    }

    // MARK: - 入口

    public static func locateGroups(for app: AppInfo) throws -> [SplashGroup] {
        let lower = app.bundleID.lowercased()
        let groups: [SplashGroup]
        if lower.contains("photoshop") {
            groups = photoshopGroups(app)
        } else if lower.contains("premierepro") {
            groups = pngGroups(app, searchDirs: ["Resources/png", "Resources"])
        } else {
            groups = genericGroups(app)
        }
        guard !groups.isEmpty else { throw LocatorError.noSplashFound(app) }
        return groups
    }

    /// 默认替换的组：优先非 beta、名为 `<x>_splash` / `SplashBackground` 的主组。
    public static func defaultGroup(from groups: [SplashGroup]) -> SplashGroup? {
        let main = groups.filter { !$0.isBeta && !$0.isExtra }
        return main.first { $0.id == "SplashBackground" } ?? main.first ?? groups.first
    }

    // MARK: - Photoshop（IconResources.idx + dat 容器）

    private static func photoshopGroups(_ app: AppInfo) -> [SplashGroup] {
        guard let index = try? PhotoshopDat.readIndex(inAppBundle: app.url) else { return [] }
        let wanted: [(record: String, id: String, label: String, beta: Bool, extra: Bool)] = [
            ("SplashBackground", "SplashBackground", "主启动画面", false, false),
            ("StaticImageSplash", "StaticImageSplash", "复古彩蛋画面（35 周年）", false, true),
            ("BetaSplash", "BetaSplash", "Beta 版启动画面", true, false),
        ]
        var groups: [SplashGroup] = []
        for w in wanted {
            guard let rec = index.record(named: w.record) else { continue }
            var variants: [SplashVariant] = []
            if rec.offLow > 0, rec.wLow > 0 {
                variants.append(SplashVariant(
                    id: "\(w.id)#low", label: "1x (\(rec.wLow)×\(rec.hLow))",
                    kind: .psDat(record: w.record, rtype: 0),
                    width: Int(rec.wLow), height: Int(rec.hLow), byteSize: Int(rec.sizeLow)
                ))
            }
            if rec.offHigh > 0, rec.wHigh > 0 {
                variants.append(SplashVariant(
                    id: "\(w.id)#high", label: "2x (\(rec.wHigh)×\(rec.hHigh))",
                    kind: .psDat(record: w.record, rtype: 1),
                    width: Int(rec.wHigh), height: Int(rec.hHigh), byteSize: Int(rec.sizeHigh)
                ))
            }
            if !variants.isEmpty {
                groups.append(SplashGroup(id: w.id, appName: w.record, variants: variants, isBeta: w.beta, isExtra: w.extra))
            }
        }
        return groups
    }

    // MARK: - PNG 文件型（Premiere Pro 及通用）

    private static func pngGroups(_ app: AppInfo, searchDirs: [String]) -> [SplashGroup] {
        var groups: [SplashGroup] = []
        for dir in searchDirs {
            let url = app.url.appendingPathComponent("Contents/\(dir)")
            groups += groupPNGFiles(in: url, app: app)
            if !groups.isEmpty { break }
        }
        return groups
    }

    private static func genericGroups(_ app: AppInfo) -> [SplashGroup] {
        let resources = app.url.appendingPathComponent("Contents/Resources")
        return groupPNGFiles(in: resources, app: app, recursive: true)
    }

    /// 把目录中的 splash PNG 按基础名分组（去掉 @2x / @3to2x 等比例后缀）。
    private static func groupPNGFiles(in dir: URL, app: AppInfo, recursive: Bool = false) -> [SplashGroup] {
        let fm = FileManager.default
        let files: [URL]
        if recursive, let enumerator = fm.enumerator(at: dir, includingPropertiesForKeys: [.isRegularFileKey]) {
            files = enumerator.compactMap { $0 as? URL }
        } else if let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isRegularFileKey]) {
            files = items
        } else {
            return []
        }

        struct Entry { let url: URL; let base: String; let scale: Double; let w: Int; let h: Int; let bytes: Int }
        var byBase: [String: [Entry]] = [:]
        for url in files {
            let ext = url.pathExtension.lowercased()
            guard ext == "png" || ext == "jpeg" || ext == "jpg" else { continue }
            let stem = url.deletingPathExtension().lastPathComponent
            guard stem.lowercased().contains("splash") else { continue }
            let (base, scale) = splitScaleSuffix(stem)
            guard let dims = PngUtil.dims(ofFile: url) else { continue }
            let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
            byBase[base, default: []].append(Entry(url: url, base: base, scale: scale, w: dims.w, h: dims.h, bytes: bytes))
        }

        var groups: [SplashGroup] = []
        for (base, entries) in byBase {
            let sorted = entries.sorted { $0.scale < $1.scale }
            guard let maxDim = sorted.map({ max($0.w, $0.h) }).max(), maxDim >= 300 else { continue }
            let isBeta = base.lowercased().contains("beta") || base.lowercased().contains("bsplash")
            let variants = sorted.map { e in
                SplashVariant(
                    id: "\(base)@\(e.scale)", label: scaleLabel(e.scale, w: e.w, h: e.h),
                    kind: .pngFile(path: e.url.path),
                    width: e.w, height: e.h, byteSize: e.bytes
                )
            }
            groups.append(SplashGroup(id: base, appName: base, variants: variants, isBeta: isBeta, isExtra: false))
        }
        return groups.sorted { $0.id < $1.id }
    }

    /// "pr_splash@3to2x" -> ("pr_splash", 1.5)；"pr_splash" -> ("pr_splash", 1)。
    private static func splitScaleSuffix(_ stem: String) -> (String, Double) {
        let known: [(suffix: String, scale: Double)] = [
            ("@3to2x", 1.5), ("@2x", 2), ("@3x", 3), ("@1.5x", 1.5), ("@1x", 1),
        ]
        for k in known where stem.lowercased().hasSuffix(k.suffix) {
            return (String(stem.dropLast(k.suffix.count)), k.scale)
        }
        return (stem, 1)
    }

    private static func scaleLabel(_ scale: Double, w: Int, h: Int) -> String {
        let tag = scale == 1 ? "1x" : (scale == 2 ? "2x" : "\(scale)x")
        return "\(tag) (\(w)×\(h))"
    }
}
