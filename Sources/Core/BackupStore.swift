import Foundation

/// 原始文件备份与恢复。备份只做一次（保留首次发现的原始状态）。
public struct BackupStore {
    /// 备份根目录。默认在用户的 Application Support 下；测试时可注入临时目录。
    public let root: URL

    public init(root: URL? = nil) {
        if let root {
            self.root = root
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            self.root = base.appendingPathComponent("pspe/backups", isDirectory: true)
        }
    }

    public struct Manifest: Codable {
        var date: Date
        var appBundle: String
        /// 相对 app bundle 的路径（始终以 "/" 分隔，规范化后）。
        var files: [String]
    }

    public static let manifestName = "manifest.json"

    public func backupDir(for app: AppInfo) -> URL {
        let safeName = app.bundleName.replacingOccurrences(of: "/", with: "_")
        return root.appendingPathComponent("\(safeName)-\(app.version)", isDirectory: true)
    }

    /// 计算 bundle 内文件的相对路径；不在该 bundle 内时返回 nil。
    static func relativePath(of file: URL, in app: AppInfo) -> String? {
        // 用路径组件比较，避免字符串前缀误判（如 X.app 与 X.app2）
        let appComponents = app.url.standardizedFileURL.pathComponents
        let fileComponents = file.standardizedFileURL.pathComponents
        guard fileComponents.count > appComponents.count,
              Array(fileComponents.prefix(appComponents.count)) == appComponents
        else { return nil }
        return fileComponents.dropFirst(appComponents.count).joined(separator: "/")
    }

    /// 首次备份给定文件（bundle 内绝对路径）。返回本次实际拷贝的文件。
    @discardableResult
    public func backup(app: AppInfo, files: [URL]) throws -> [URL] {
        let fm = FileManager.default
        let dir = backupDir(for: app)
        let manifestURL = dir.appendingPathComponent(Self.manifestName)
        var manifest: Manifest
        if fm.fileExists(atPath: manifestURL.path) {
            // 清单已存在：必须能读出来才能续写。读不出来就报错，绝不覆盖——
            // 否则等于抹掉用户已有的恢复入口。
            manifest = try readManifest(for: app)
                ?? Manifest(date: Date(), appBundle: app.bundleName, files: [])
        } else {
            manifest = Manifest(date: Date(), appBundle: app.bundleName, files: [])
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        var copied: [URL] = []
        for file in files {
            guard let rel = Self.relativePath(of: file, in: app) else { continue }
            let dest = dir.appendingPathComponent(rel, isDirectory: false)
            // 已备份则保留首次的原始状态：后续替换（可能已是被改过的资源）不覆盖它
            let alreadyRecorded = manifest.files.contains(rel)
            if !fm.fileExists(atPath: dest.path) {
                guard !alreadyRecorded else { throw BackupError.missingFile(dest.path) }
                try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.copyItem(at: file, to: dest)
                copied.append(file)
            }
            // 上次可能在拷贝后、写入清单前中断，补录已保存的原始文件。
            if !alreadyRecorded { manifest.files.append(rel) }
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(manifest).write(to: manifestURL, options: .atomic)
        return copied
    }

    /// 备份中的原始文件 → bundle 内目标路径。
    public func restoreSources(for app: AppInfo) throws -> [(staged: URL, target: URL)] {
        guard let manifest = try readManifest(for: app) else { return [] }
        let dir = backupDir(for: app)
        var result: [(URL, URL)] = []
        for rel in manifest.files {
            // 只接受 bundle 内的相对路径：拒绝 ".."、以 "/" 开头（会被当作绝对路径）等越界成分
            guard !rel.hasPrefix("/") else { continue }
            let components = rel.split(separator: "/").map(String.init)
            guard !components.isEmpty, !components.contains("..") else { continue }
            let src = dir.appendingPathComponent(rel, isDirectory: false)
            guard FileManager.default.fileExists(atPath: src.path) else {
                throw BackupError.missingFile(src.path)
            }
            result.append((src, app.url.appendingPathComponent(rel)))
        }
        return result
    }

    /// 读清单。文件不存在返回 nil；文件存在但无法解析时抛错（调用方不得当作"没有备份"处理）。
    private func readManifest(for app: AppInfo) throws -> Manifest? {
        let manifestURL = backupDir(for: app).appendingPathComponent(Self.manifestName)
        guard FileManager.default.fileExists(atPath: manifestURL.path) else { return nil }
        let data = try Data(contentsOf: manifestURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode(Manifest.self, from: data)
        } catch {
            throw BackupError.corruptManifest(manifestURL.path)
        }
    }

    public enum BackupError: Error, CustomStringConvertible {
        /// 清单存在但读不出来。为避免覆盖掉已有的恢复入口，拒绝继续操作。
        case corruptManifest(String)
        case missingFile(String)

        public var description: String {
            switch self {
            case let .corruptManifest(path):
                return "备份清单已损坏，无法读取：\(path)。为避免丢失已有的原始备份，操作已中止。"
            case let .missingFile(path):
                return "备份文件缺失，操作已中止：\(path)"
            }
        }
    }

    /// 是否有可用备份。清单损坏时同样返回 true：界面应据此提示用户，
    /// 而不是显示"没有备份"去诱导继续操作（真正的保护在 backup() 里，会拒绝覆盖）。
    public func hasBackup(for app: AppInfo) -> Bool {
        do {
            return try readManifest(for: app).map { !$0.files.isEmpty } ?? false
        } catch {
            return true
        }
    }

    /// 恢复完成后归档本轮备份：之后界面不再显示"已有备份"，下一次替换会重新备份当时的原始状态。
    ///
    /// 归档的是整个备份目录而不只是清单——否则上一轮的旧文件还留在原位，下一轮备份时会被
    /// 当作"已备份"跳过，导致新清单为空、恢复时写回的是上一轮的旧图。
    public func markRestored(for app: AppInfo) throws {
        let dir = backupDir(for: app)
        let manifestURL = dir.appendingPathComponent(Self.manifestName)
        guard FileManager.default.fileExists(atPath: manifestURL.path) else { return }
        let fm = FileManager.default
        let parent = dir.deletingLastPathComponent()
        let base = dir.lastPathComponent
        // 找一个不冲突的归档名：<原名>.restored-<时间戳>[-n]
        var archiveURL = parent.appendingPathComponent("\(base).restored-\(Int(Date().timeIntervalSince1970))", isDirectory: true)
        var n = 1
        while fm.fileExists(atPath: archiveURL.path) {
            archiveURL = parent.appendingPathComponent("\(base).restored-\(Int(Date().timeIntervalSince1970))-\(n)", isDirectory: true)
            n += 1
        }
        try fm.moveItem(at: dir, to: archiveURL)
    }
}
