import Foundation
@testable import Core

func testSafeWriterAndBackup() {
    runCase("子进程：大量标准错误输出不会阻塞") {
        let output = try Privilege.run("/bin/dd if=/dev/zero bs=65536 count=4 >&2 2>/dev/null && /usr/bin/printf ok")
        checkEqual(output, "ok", "应返回标准输出")
    }

    // ---------------------------------------------------------------- 安全写入
    runCase("安全写入：替换内容且保留目标权限") {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pspe-sw-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let target = dir.appendingPathComponent("t.bin")
        try Data("ORIGINAL".utf8).write(to: target)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: target.path)

        let staged = dir.appendingPathComponent("new.bin")
        try Data("NEW-CONTENT".utf8).write(to: staged)

        let script = dir.appendingPathComponent("apply.sh")
        try SafeWriter.makeScript(
            copies: [SafeWriter.Copy(source: staged, target: target)], afterAll: [], scriptURL: script
        )
        try Privilege.runScript(script, asRoot: false)

        checkEqual(try Data(contentsOf: target), Data("NEW-CONTENT".utf8), "内容应被替换")
        let mode = try FileManager.default.attributesOfItem(atPath: target.path)[.posixPermissions] as? Int
        checkEqual(mode, 0o755, "目标权限应保留（cp -f 会丢成 644）")
        // 不留下临时文件
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.contains("pspe-tmp") }
        checkEqual(leftovers, [], "不应残留临时文件")
    }

    runCase("安全写入：staging 缺失时目标保持原样") {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pspe-sw-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let target = dir.appendingPathComponent("t.bin")
        try Data("ORIGINAL".utf8).write(to: target)
        let missing = dir.appendingPathComponent("does-not-exist.bin")

        let script = dir.appendingPathComponent("apply.sh")
        try SafeWriter.makeScript(
            copies: [SafeWriter.Copy(source: missing, target: target)], afterAll: [], scriptURL: script
        )
        checkThrows("staging 缺失必须报错") { try Privilege.runScript(script, asRoot: false) }
        checkEqual(try Data(contentsOf: target), Data("ORIGINAL".utf8), "失败时目标必须保持原样")
        check(!FileManager.default.fileExists(atPath: target.path + ".pspe-tmp-0"), "失败后不应残留临时文件")
    }

    runCase("安全写入：第二个文件失败时第一个已替换、后续步骤不执行") {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pspe-sw-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let a = dir.appendingPathComponent("a.bin"), b = dir.appendingPathComponent("b.bin")
        try Data("A-OLD".utf8).write(to: a)
        try Data("B-OLD".utf8).write(to: b)
        let newA = dir.appendingPathComponent("a-new.bin")
        try Data("A-NEW".utf8).write(to: newA)
        let marker = dir.appendingPathComponent("after-ran")
        let missing = dir.appendingPathComponent("missing.bin")

        let script = dir.appendingPathComponent("apply.sh")
        try SafeWriter.makeScript(
            copies: [
                SafeWriter.Copy(source: newA, target: a),
                SafeWriter.Copy(source: missing, target: b), // 失败点
            ],
            afterAll: ["touch \(Privilege.shellQuote(marker.path))"], scriptURL: script
        )
        checkThrows("第二个文件失败必须整体报错") { try Privilege.runScript(script, asRoot: false) }
        checkEqual(try Data(contentsOf: a), Data("A-NEW".utf8), "第一个文件已替换")
        checkEqual(try Data(contentsOf: b), Data("B-OLD".utf8), "失败的目标必须保持原样")
        check(!FileManager.default.fileExists(atPath: marker.path), "失败后不应执行后续步骤（如重签）")
    }

    runCase("脚本内容：包含属主/权限恢复与原子重命名步骤") {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pspe-sw-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let script = dir.appendingPathComponent("apply.sh")
        try SafeWriter.makeScript(
            copies: [SafeWriter.Copy(
                source: dir.appendingPathComponent("s with 'quote' and \"dq\".bin"),
                target: dir.appendingPathComponent("t with 'quote' and \"dq\".bin")
            )],
            afterAll: ["echo done"], scriptURL: script
        )
        let text = try String(contentsOf: script, encoding: .utf8)
        check(text.contains("stat -f '%u %g %Lp'"), "应记录原属主与权限")
        check(text.contains("chown "), "应恢复属主")
        check(text.contains("chmod "), "应恢复权限")
        check(text.contains("mv -f "), "应以重命名完成原子替换")
        check(!text.contains("cp -f"), "不应使用 cp -f（会丢失目标属主/权限）")
        check(text.contains("pspe-tmp-0"), "临时文件应唯一命名")

        // 行为验证：路径含单引号、双引号、空格、$ 和中文时，脚本仍必须正确替换且不误伤旁边文件
        let tricky = "it's a \"tricky\" $HOME 文件.bin"
        let target = dir.appendingPathComponent(tricky)
        let bystander = dir.appendingPathComponent("bystander.bin")
        let staged = dir.appendingPathComponent("staged \"'\(tricky)")
        try Data("OLD".utf8).write(to: target)
        try Data("UNTOUCHED".utf8).write(to: bystander)
        try Data("TRICKY-NEW".utf8).write(to: staged)

        try SafeWriter.makeScript(
            copies: [SafeWriter.Copy(source: staged, target: target)], afterAll: [], scriptURL: script
        )
        try Privilege.runScript(script, asRoot: false)
        checkEqual(try Data(contentsOf: target), Data("TRICKY-NEW".utf8), "特殊字符路径应被正确替换")
        checkEqual(try Data(contentsOf: bystander), Data("UNTOUCHED".utf8), "旁边的文件不应被误伤")
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.contains("pspe-tmp") }
        checkEqual(leftovers, [], "不应残留临时文件")
    }

    // ---------------------------------------------------------------- 备份存储
    runCase("备份存储：只备份首次原始状态，恢复来源正确，归档后不再显示有备份") {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pspe-bk-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = BackupStore(root: dir)
        let built = try FakeApp.build(.premiere())
        defer { FakeApp.remove(built) }

        let targets = ["png/pr_splash.png", "png/pr_splash@2x.png"].map { built.resource($0) }
        let copied = try store.backup(app: built.app, files: targets)
        checkEqual(copied.count, 2, "首次应备份 2 个文件")
        check(store.hasBackup(for: built.app), "应有备份")

        // 改写目标后再备份：不应覆盖首次的原始内容
        let first = built.resource("png/pr_splash.png")
        let originalBytes = built.originals["png/pr_splash.png"]!
        try Data("TAMPERED".utf8).write(to: first)
        let copiedAgain = try store.backup(app: built.app, files: targets)
        checkEqual(copiedAgain, [], "已备份的文件不应重复备份")

        let sources = try store.restoreSources(for: built.app)
        checkEqual(sources.count, 2, "应能恢复 2 个文件")
        let restoredSplash = sources.first { $0.target.lastPathComponent == "pr_splash.png" }
        let restoredData = try require(restoredSplash.map { try Data(contentsOf: $0.staged) }, "应能读到备份内容")
        checkEqual(restoredData, originalBytes, "备份保存的必须是首次的原始内容，而非被改写后的")

        try store.markRestored(for: built.app)
        check(!store.hasBackup(for: built.app), "恢复后不应再显示已有备份")
        checkEqual(try store.restoreSources(for: built.app).count, 0, "恢复后不应再有可恢复来源")

        // 归档后再次替换：应重新备份"当前的原始状态"
        try Data("ORIGINAL-AGAIN".utf8).write(to: first)
        let third = try store.backup(app: built.app, files: [first])
        checkEqual(third.count, 1, "归档后应能重新备份")

        let backup = try require(try store.restoreSources(for: built.app).first, "缺少备份文件")
        let manifest = store.backupDir(for: built.app).appendingPathComponent(BackupStore.manifestName)
        try FileManager.default.removeItem(at: manifest)
        try Data("CHANGED".utf8).write(to: first)
        checkEqual(try store.backup(app: built.app, files: [first]).count, 0, "补录清单时应保留备份")
        checkEqual(try store.restoreSources(for: built.app).count, 1, "重试应找回已保存的备份")
        checkEqual(try Data(contentsOf: backup.staged), Data("ORIGINAL-AGAIN".utf8), "备份仍保存原内容")

        try FileManager.default.removeItem(at: backup.staged)
        checkThrows("缺失的原始备份不可用当前文件补写") { try store.backup(app: built.app, files: [first]) }
        checkThrows("原始备份缺失时恢复应报错") { _ = try store.restoreSources(for: built.app) }
    }

    runCase("备份存储：拒绝 bundle 外的路径与越界的清单项") {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pspe-bk-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = BackupStore(root: dir)
        let built = try FakeApp.build(.premiere())
        defer { FakeApp.remove(built) }

        let outside = dir.appendingPathComponent("outside.bin")
        try Data("X".utf8).write(to: outside)
        checkEqual(try store.backup(app: built.app, files: [outside]).count, 0, "bundle 外文件不应被备份")
        check(!store.hasBackup(for: built.app), "空备份不应算作有备份")

        // 手写一份带越界项的清单（清单路径相对 bundle 根）
        let manifestDir = store.backupDir(for: built.app)
        try FileManager.default.createDirectory(at: manifestDir, withIntermediateDirectories: true)
        let absPath = dir.appendingPathComponent("abs-should-not-restore.bin").path
        let m = BackupStore.Manifest(
            date: Date(), appBundle: built.app.bundleName,
            files: ["../../../etc/passwd", "/etc/hosts", absPath, "Contents/Resources/png/ok.png"]
        )
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        try enc.encode(m).write(to: manifestDir.appendingPathComponent(BackupStore.manifestName))
        let okDir = manifestDir.appendingPathComponent("Contents/Resources/png")
        try FileManager.default.createDirectory(at: okDir, withIntermediateDirectories: true)
        try Data("OK".utf8).write(to: okDir.appendingPathComponent("ok.png"))
        let sources = try store.restoreSources(for: built.app)
        checkEqual(sources.map { $0.target.path }, [built.resource("png/ok.png").path], "越界清单项必须被忽略")
    }

    runCase("备份存储：清单损坏时拒绝覆盖，并报告为有备份") {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pspe-bk-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = BackupStore(root: dir)
        let built = try FakeApp.build(.premiere())
        defer { FakeApp.remove(built) }
        let target = built.resource("png/pr_splash.png")

        _ = try store.backup(app: built.app, files: [target])
        let manifestURL = store.backupDir(for: built.app).appendingPathComponent(BackupStore.manifestName)
        let good = try Data(contentsOf: manifestURL)

        // 模拟清单损坏
        try Data("{ not json".utf8).write(to: manifestURL)
        check(store.hasBackup(for: built.app), "清单损坏时不应显示为'没有备份'")
        checkThrows("清单损坏时 backup 必须报错") {
            _ = try store.backup(app: built.app, files: [built.resource("png/pr_splash@2x.png")])
        }
        checkEqual(try Data(contentsOf: manifestURL), Data("{ not json".utf8), "不得覆盖已存在的清单文件")

        // 恢复清单后一切正常
        try good.write(to: manifestURL)
        checkEqual(try store.restoreSources(for: built.app).count, 1, "清单恢复后应可正常读取")
    }
}
