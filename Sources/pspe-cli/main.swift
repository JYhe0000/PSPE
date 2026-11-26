import Foundation
import Core

let help = """
pspe — Adobe 启动图替换工具（macOS）

用法:
  pspe list                          列出已识别的 Adobe 应用与启动图资源
  pspe replace <应用名> <图片路径> [--group id] [--beta] [--force] [--dry-run]
                                     替换启动图（自动备份 + ad-hoc 重签）
                                     --dry-run 只生成计划与预览，不写入
  pspe restore <应用名>              恢复原始启动图
  pspe preview <应用名> <图片路径> [--group id]
                                     生成各变体替换后的预览图到 /tmp/pspe-preview/

说明:
  - dat 型应用（Photoshop）新图超长时自动追加到 dat 尾部并更新索引；
  - 写入 /Applications 内文件与重签需要管理员授权（osascript 弹窗），
    或直接以 sudo 运行本命令。
"""

func findApp(_ needle: String) -> AppInfo? {
    let apps = AppDiscovery.discoverApps()
    let matches = apps.filter {
        $0.name.localizedCaseInsensitiveContains(needle)
            || $0.bundleName.localizedCaseInsensitiveContains(needle)
            || $0.bundleID.localizedCaseInsensitiveContains(needle)
    }
    if matches.count == 1 { return matches[0] }
    if matches.count > 1 {
        print("匹配到多个应用，请用更精确的名称:")
        matches.forEach { print("  - \($0.name) [\($0.bundleName)]") }
    }
    return nil
}

func loadGroups(_ app: AppInfo) -> [SplashGroup] {
    do {
        return try SplashLocator.locateGroups(for: app)
    } catch {
        print("定位启动图失败: \(error)")
        exit(1)
    }
}

func pickGroup(_ groups: [SplashGroup], explicit: String?, wantBeta: Bool) -> SplashGroup {
    if let explicit {
        guard let g = groups.first(where: { $0.id == explicit }) else {
            print("未找到组 \"\(explicit)\"。可用组: \(groups.map { $0.id }.joined(separator: ", "))")
            exit(1)
        }
        return g
    }
    if wantBeta, let beta = groups.first(where: { $0.isBeta }) { return beta }
    guard let g = SplashLocator.defaultGroup(from: groups) else {
        print("没有可替换的组")
        exit(1)
    }
    return g
}

let backups = BackupStore()
let args = Array(CommandLine.arguments.dropFirst())
guard let cmd = args.first else { print(help); exit(0) }

switch cmd {
case "list":
    let apps = AppDiscovery.discoverApps()
    if apps.isEmpty { print("未发现 Adobe 应用"); exit(0) }
    for app in apps {
        print("\(app.name)  [\(app.version)]")
        print("  路径: \(app.url.path)")
        print("  Bundle ID: \(app.bundleID)")
        print("  状态: \(Replacer.isAppRunning(app) ? "运行中" : "未运行")\(backups.hasBackup(for: app) ? "，已有原始备份" : "")")
        do {
            let groups = try SplashLocator.locateGroups(for: app)
            for g in groups {
                let tags = [g.isBeta ? "beta" : nil, g.isExtra ? "extra" : nil].compactMap { $0 }.joined(separator: ",")
                print("  组 \(g.id)\(tags.isEmpty ? "" : " (\(tags))"):")
                for v in g.variants {
                    print("    - \(v.label)  \(v.byteSize)B")
                }
            }
        } catch {
            print("  未找到启动图资源: \(error)")
        }
        print()
    }

case "replace":
    var a = Array(args.dropFirst())
    var groupID: String?
    var wantBeta = false
    var force = false
    var dryRun = false
    var positional: [String] = []
    while let x = a.first {
        a.removeFirst()
        switch x {
        case "--group": groupID = a.isEmpty ? nil : a.removeFirst()
        case "--beta": wantBeta = true
        case "--force": force = true
        case "--dry-run": dryRun = true
        default: positional.append(x)
        }
    }
    guard positional.count == 2 else { print(help); exit(1) }
    guard let app = findApp(positional[0]) else { print("未找到应用 \"\(positional[0])\""); exit(1) }
    let imageURL = URL(fileURLWithPath: (positional[1] as NSString).expandingTildeInPath)
    guard FileManager.default.fileExists(atPath: imageURL.path) else { print("图片不存在: \(imageURL.path)"); exit(1) }

    let groups = loadGroups(app)
    let group = pickGroup(groups, explicit: groupID, wantBeta: wantBeta)
    print("目标: \(app.name) 组 \"\(group.id)\"（\(group.variants.count) 个变体）")

    do {
        if !dryRun, Replacer.isAppRunning(app), !force {
            throw Replacer.ReplaceError.appRunning(app)
        }
        let plan = try Replacer.makePlan(app: app, group: group, imageURL: imageURL)
        plan.summary.forEach { print("  " + $0) }
        if dryRun {
            print("（--dry-run）已生成替换计划，目标应用未改动。")
            try? FileManager.default.removeItem(at: plan.stagingDir)
            exit(0)
        }
        print("执行替换（需要管理员授权）...")
        let report = try Replacer.execute(plan: plan, allowWhenRunning: force)
        print(report)
        print("✅ 完成。启动 \(app.name) 查看新启动图；如需还原: pspe restore \(positional[0])")
    } catch {
        print("替换失败: \(error)")
        exit(1)
    }

case "restore":
    guard let app = findApp(args.count > 1 ? args[1] : "") else { print("未找到应用"); exit(1) }
    do {
        print(try Replacer.restore(app: app))
        print("✅ 已还原并重签。")
    } catch {
        print("恢复失败: \(error)")
        exit(1)
    }

case "preview":
    var groupID: String?
    var positional: [String] = []
    var rest = Array(args.dropFirst())
    while !rest.isEmpty {
        let x = rest.removeFirst()
        if x == "--group" { groupID = rest.isEmpty ? nil : rest.removeFirst() } else { positional.append(x) }
    }
    guard positional.count == 2 else { print(help); exit(1) }
    guard let app = findApp(positional[0]) else { print("未找到应用"); exit(1) }
    let imageURL = URL(fileURLWithPath: (positional[1] as NSString).expandingTildeInPath)
    let groups = loadGroups(app)
    let group = pickGroup(groups, explicit: groupID, wantBeta: false)

    let outDir = URL(fileURLWithPath: "/tmp/pspe-preview/\(group.id)")
    try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
    for variant in group.variants {
        let out = outDir.appendingPathComponent("\(variant.id).png")
        _ = try ImageFit.coverCropPNG(sourceURL: imageURL, width: variant.width, height: variant.height, outURL: out)
        print("预览: \(out.path)")
    }

default:
    print(help)
    exit(cmd == "help" ? 0 : 1)
}
