import Foundation

/// 扫描本机已安装的 Adobe 应用。
public enum AppDiscovery {
    /// 默认扫描目录：系统级与用户级 Applications。
    public static let defaultSearchDirectories: [URL] = [
        URL(fileURLWithPath: "/Applications"),
        URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Applications"),
    ]

    /// - Parameters:
    ///   - directories: 扫描目录；默认为系统与用户的 Applications（测试时可注入临时目录）
    public static func discoverApps(directories: [URL] = defaultSearchDirectories) -> [AppInfo] {
        var seen = Set<String>()
        var apps: [AppInfo] = []
        for dir in directories {
            for appURL in appBundles(in: dir) {
                guard let info = readAppInfo(at: appURL), info.bundleID.hasPrefix("com.adobe.") else { continue }
                // 同一 bundle 可能同时出现在顶层和厂商子目录，按真实路径去重
                guard seen.insert(info.url.resolvingSymlinksInPath().path).inserted else { continue }
                apps.append(info)
            }
        }
        return apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// 收集目录下的 .app：顶层，以及厂商子目录（如 "/Applications/Adobe Photoshop 2026/"）下一层。
    static func appBundles(in dir: URL) -> [URL] {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
        ) else { return [] }

        var result: [URL] = []
        for item in items {
            if item.pathExtension == "app" {
                result.append(item)
                continue
            }
            // Adobe 的安装目录本身不是 bundle，往里再看一层
            guard (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
            guard let children = try? fm.contentsOfDirectory(
                at: item, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
            ) else { continue }
            result += children.filter { $0.pathExtension == "app" }
        }
        return result
    }

    public static func readAppInfo(at url: URL) -> AppInfo? {
        guard let bundle = Bundle(url: url), let info = bundle.infoDictionary else { return nil }
        let bundleID = info["CFBundleIdentifier"] as? String ?? ""
        guard !bundleID.isEmpty else { return nil }
        let bundleName = url.lastPathComponent
        let name = (info["CFBundleName"] as? String)
            ?? (info["CFBundleDisplayName"] as? String)
            ?? (bundleName as NSString).deletingPathExtension
        let version = (info["CFBundleShortVersionString"] as? String) ?? "unknown"
        return AppInfo(name: name, bundleName: bundleName, url: url, bundleID: bundleID, version: version)
    }
}
