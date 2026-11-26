import Foundation
import AppKit

/// 替换编排：生成计划（staging）→ 备份 → 提权安全写入 → ad-hoc 重签 → 校验。
public enum Replacer {
    public enum ReplaceError: Error, CustomStringConvertible {
        case appRunning(AppInfo)
        case mixedKinds
        case noBackup(AppInfo)
        case postWriteMismatch(String)

        public var description: String {
            switch self {
            case let .appRunning(app): return "\(app.name) 正在运行，请先退出再替换"
            case .mixedKinds: return "同一组内混用了不同的资源类型"
            case let .noBackup(app): return "\(app.name) 没有可用备份，无法恢复"
            case let .postWriteMismatch(path):
                return "写入后校验失败（内容与预期不一致）：\(path)。请用备份目录中的原始文件手动还原。"
            }
        }
    }

    public struct Plan {
        public let app: AppInfo
        public let group: SplashGroup
        public let stagingDir: URL
        public let copies: [(staged: URL, target: URL)]
        public let summary: [String]
    }

    public static func isAppRunning(_ app: AppInfo) -> Bool {
        guard let bundle = Bundle(url: app.url), let id = bundle.bundleIdentifier else { return false }
        return !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty
    }

    /// 目标文件当前用户是否可写（决定是否需要管理员授权）。
    public static func needsElevation(for copies: [(staged: URL, target: URL)]) -> Bool {
        if Privilege.isRoot { return false }
        return copies.contains { !FileManager.default.isWritableFile(atPath: $0.target.path) }
    }

    // MARK: - 计划

    /// 生成替换计划：按变体尺寸生成新 PNG，dat 型会产出补丁后的 idx/dat 副本。
    public static func makePlan(app: AppInfo, group: SplashGroup, imageURL: URL) throws -> Plan {
        let stagingDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pspe-staging-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)
            return try makePlan(app: app, group: group, imageURL: imageURL, stagingDir: stagingDir)
        } catch {
            // 失败时不留下半截 staging 目录
            try? FileManager.default.removeItem(at: stagingDir)
            throw error
        }
    }

    static func makePlan(app: AppInfo, group: SplashGroup, imageURL: URL, stagingDir: URL) throws -> Plan {
        guard let first = group.variants.first else { throw ReplaceError.mixedKinds }

        var copies: [(staged: URL, target: URL)] = []
        var summary: [String] = []

        switch first.kind {
        case .pngFile:
            for variant in group.variants {
                guard case let .pngFile(path) = variant.kind else { throw ReplaceError.mixedKinds }
                // 变体可能同名但位于不同目录，用变体 id 区分 staging 文件名
                let staged = stagingDir.appendingPathComponent(SafeWriter.stagingName(for: variant))
                let bytes = try ImageFit.coverCropPNG(sourceURL: imageURL, width: variant.width, height: variant.height, outURL: staged)
                summary.append("\(variant.label)：\(bytes) 字节（原 \(variant.byteSize)）")
                copies.append((staged, URL(fileURLWithPath: path)))
            }

        case .psDat:
            let index = try PhotoshopDat.readIndex(inAppBundle: app.url)
            var replacements: [PhotoshopDat.Replacement] = []
            for variant in group.variants {
                guard case let .psDat(record, rtype) = variant.kind else { throw ReplaceError.mixedKinds }
                guard let recIndex = index.recordIndex(named: record) else {
                    throw PhotoshopDat.DatError.recordNotFound(record)
                }
                let staged = stagingDir.appendingPathComponent("\(record)_\(rtype).png")
                let bytes = try ImageFit.coverCropPNG(sourceURL: imageURL, width: variant.width, height: variant.height, outURL: staged)
                summary.append("\(variant.label)：\(bytes) 字节（原 \(variant.byteSize)）")
                replacements.append(PhotoshopDat.Replacement(
                    recordIndex: recIndex, rtype: rtype,
                    png: try Data(contentsOf: staged)
                ))
            }
            let plan = try PhotoshopDat.planWrite(index: index, replacements: replacements)
            summary += plan.applied
            copies += try PhotoshopDat.applyPlan(index: index, plan: plan, stagingDir: stagingDir)
        }

        // 同一目标不能被写两次（否则备份与写入顺序会有歧义）
        var seen = Set<String>()
        for copy in copies {
            let key = copy.target.standardizedFileURL.path
            guard seen.insert(key).inserted else {
                throw ReplaceError.mixedKinds
            }
        }
        return Plan(app: app, group: group, stagingDir: stagingDir, copies: copies, summary: summary)
    }

    // MARK: - 执行

    /// 备份 → 安全写入 → ad-hoc 重签 → 校验。
    /// - Parameters:
    ///   - allowWhenRunning: 目标应用运行中也执行
    ///   - asRoot: 目标不可写时是否提权；false 且需要提权时直接报错（测试与 dry-run 用）
    @discardableResult
    public static func execute(
        plan: Plan, allowWhenRunning: Bool = false, asRoot: Bool = true,
        backups: BackupStore = BackupStore()
    ) throws -> String {
        defer { try? FileManager.default.removeItem(at: plan.stagingDir) }
        if isAppRunning(plan.app), !allowWhenRunning { throw ReplaceError.appRunning(plan.app) }
        // 目标当前用户可写时不提权（不弹授权）
        let needRoot = asRoot && needsElevation(for: plan.copies)

        // 1. 备份将被覆盖的原始文件（只备份第一次遇到的）
        try backups.backup(app: plan.app, files: plan.copies.map { $0.target })

        // 2. 生成脚本并执行：安全替换 + 重签
        let scriptURL = plan.stagingDir.appendingPathComponent("pspe-apply.sh")
        let resign = "codesign --force --sign - \(Privilege.shellQuote(plan.app.url.path))"
        try SafeWriter.makeScript(
            copies: plan.copies.map { SafeWriter.Copy(source: $0.staged, target: $0.target) },
            afterAll: [resign], scriptURL: scriptURL
        )
        try Privilege.runScript(scriptURL, asRoot: needRoot)

        // 3. 写后校验：目标内容必须与 staging 一致
        for copy in plan.copies {
            guard FileManager.default.contentsEqual(atPath: copy.staged.path, andPath: copy.target.path) else {
                throw ReplaceError.postWriteMismatch(copy.target.path)
            }
        }

        // 4. 校验签名
        let verify = try? Privilege.run("codesign --verify \(Privilege.shellQuote(plan.app.url.path))")

        var report = plan.summary.joined(separator: "\n")
        report += "\n已重签：\(verify != nil ? "签名校验通过" : "警告：签名校验未通过")"
        return report
    }

    // MARK: - 恢复

    @discardableResult
    public static func restore(app: AppInfo, asRoot: Bool = true, backups: BackupStore = BackupStore()) throws -> String {
        let sources = try backups.restoreSources(for: app)
        guard !sources.isEmpty else { throw ReplaceError.noBackup(app) }
        if isAppRunning(app) { throw ReplaceError.appRunning(app) }

        let stagingDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pspe-restore-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: stagingDir) }

        let scriptURL = stagingDir.appendingPathComponent("pspe-restore.sh")
        let resign = "codesign --force --sign - \(Privilege.shellQuote(app.url.path))"
        try SafeWriter.makeScript(
            copies: sources.map { SafeWriter.Copy(source: $0.staged, target: $0.target) },
            afterAll: [resign], scriptURL: scriptURL
        )
        let needRoot = asRoot && needsElevation(for: sources)
        try Privilege.runScript(scriptURL, asRoot: needRoot)

        // 写后校验，全部通过后才归档备份清单
        for source in sources {
            guard FileManager.default.contentsEqual(atPath: source.staged.path, andPath: source.target.path) else {
                throw ReplaceError.postWriteMismatch(source.target.path)
            }
        }
        try Privilege.run("codesign --verify \(Privilege.shellQuote(app.url.path))")
        try backups.markRestored(for: app)

        let files = sources.map { $0.target.lastPathComponent }.joined(separator: "、")
        return "已恢复 \(sources.count) 个文件并重签：\(files)"
    }
}
