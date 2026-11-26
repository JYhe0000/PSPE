import Foundation
@testable import Core

/// 用合成假 .app 验证定位 → 替换 → 备份 → 重签 → 恢复 全流程。
/// 全程只在临时目录，绝不触碰 /Applications 下的真实 Adobe 软件。
func testEndToEnd() {
    runCase("定位：Premiere 风格 PNG 分组、过滤与排序") {
        let built = try FakeApp.build(.premiere())
        defer { FakeApp.remove(built) }

        let groups = try SplashLocator.locateGroups(for: built.app)
        let ids = groups.map { $0.id }
        check(ids.contains("pr_splash"), "应有主组 pr_splash：\(ids)")
        check(ids.contains("pr_beta_splash"), "应有 beta 组：\(ids)")
        check(!ids.contains("other"), "非 splash 命名的文件不应入组：\(ids)")
        check(!ids.contains("splash_icon"), "过小的图标图应被过滤：\(ids)")

        let main = try require(groups.first { $0.id == "pr_splash" }, "主组缺失")
        checkEqual(main.variants.count, 3, "应有 1x/1.5x/2x 三个变体")
        for variant in main.variants {
            let template = try SplashArtwork.templatePNG(for: variant, in: built.app)
            checkEqual(PngUtil.dims(from: template)?.w, variant.width, "PNG 模板宽度")
            checkEqual(PngUtil.dims(from: template)?.h, variant.height, "PNG 模板高度")
        }
        checkEqual(main.variants.map { $0.width }, [766, 1149, 1532], "按比例升序")
        checkEqual(SplashLocator.defaultGroup(from: groups)?.id, "pr_splash", "默认组应是主组")
        let beta = try require(groups.first { $0.id == "pr_beta_splash" }, "beta 组缺失")
        check(beta.isBeta, "beta 组应标记 isBeta")
    }

    runCase("定位：Photoshop 风格 dat 组（主画面 + 彩蛋 + Beta）") {
        let built = try FakeApp.build(.photoshop())
        defer { FakeApp.remove(built) }

        let groups = try SplashLocator.locateGroups(for: built.app)
        checkEqual(groups.map { $0.id }, ["SplashBackground", "StaticImageSplash", "BetaSplash"], "组与顺序")
        let main = try require(groups.first { $0.id == "SplashBackground" }, "主组缺失")
        checkEqual(main.variants.count, 2, "1x + 2x")
        checkEqual(main.variants.map { $0.kind }, [
            SplashVariant.Kind.psDat(record: "SplashBackground", rtype: 0),
            SplashVariant.Kind.psDat(record: "SplashBackground", rtype: 1),
        ], "变体应为 dat 型 low/high")
        checkEqual(SplashLocator.defaultGroup(from: groups)?.id, "SplashBackground", "默认组")
        checkEqual(groups.first { $0.id == "StaticImageSplash" }?.isExtra, true, "彩蛋应标记 isExtra")
    }

    runCase("发现：按注入目录扫描 Adobe 应用") {
        let a = try FakeApp.build(.premiere())
        defer { FakeApp.remove(a) }
        let b = try FakeApp.build(.photoshop())
        defer { FakeApp.remove(b) }
        let c = try FakeApp.build(.noSplash())
        defer { FakeApp.remove(c) }

        let apps = AppDiscovery.discoverApps(directories: [a.root, b.root, c.root])
        checkEqual(apps.count, 3, "应发现 3 个应用")
        check(apps.contains { $0.bundleID == a.app.bundleID }, "应包含假 PR")
        check(apps.contains { $0.bundleID == b.app.bundleID }, "应包含假 PS")
        check(apps.allSatisfy { $0.bundleID.hasPrefix("com.adobe.") }, "只应包含 Adobe 应用")
    }

    runCase("全流程（PNG 型）：替换 → 校验 → 恢复，其余文件不被波及") {
        let built = try FakeApp.build(.premiere())
        defer { FakeApp.remove(built) }
        let backups = BackupStore(root: built.root.appendingPathComponent("backups"))

        // 源图：一张比例不同的图（1200×900），验证 cover 裁切
        let source = built.root.appendingPathComponent("source.png")
        try TestImage.makePatternPNG(width: 1200, height: 900).write(to: source)

        let groups = try SplashLocator.locateGroups(for: built.app)
        let group = try require(SplashLocator.defaultGroup(from: groups), "缺默认组")

        // 计划：staging 文件尺寸必须逐像素等于目标
        let plan = try Replacer.makePlan(app: built.app, group: group, imageURL: source)
        checkEqual(plan.copies.count, 3, "三个变体")
        for copy in plan.copies {
            let dims = PngUtil.dims(from: try Data(contentsOf: copy.staged))
            let variant = try require(
                group.variants.first { $0.kind == .pngFile(path: copy.target.path) },
                "变体缺失"
            )
            checkEqual(dims?.w, variant.width, "\(variant.id) 宽度")
            checkEqual(dims?.h, variant.height, "\(variant.id) 高度")
        }

        // 执行（假 app 的文件当前用户可写 → 不提权；运行状态与真实机器无关 → 放行）
        let report = try Replacer.execute(plan: plan, allowWhenRunning: true, backups: backups)
        check(report.contains("签名校验通过"), "重签后签名校验应通过：\(report)")

        // 目标已被替换：尺寸正确、内容与原文件不同
        for variant in group.variants {
            guard case let .pngFile(path) = variant.kind else { continue }
            let rel = try require(
                BackupStore.relativePath(of: URL(fileURLWithPath: path), in: built.app),
                "无法计算相对路径"
            )
            let data = try Data(contentsOf: URL(fileURLWithPath: path))
            let dims = PngUtil.dims(from: data)
            checkEqual(dims?.w, variant.width, "\(rel) 替换后宽度")
            checkEqual(dims?.h, variant.height, "\(rel) 替换后高度")
            check(data != built.originals[rel], "\(rel) 内容应有变化")
        }
        check(backups.hasBackup(for: built.app), "替换后应有备份")

        // 其余文件不被波及
        for rel in ["png/pr_beta_splash.png", "png/other.png", "png/splash_icon.png"] {
            checkEqual(try built.current(rel), built.originals[rel]!, "\(rel) 不应被改动")
        }

        // 签名整体有效
        try Privilege.run("codesign --verify \(Privilege.shellQuote(built.appURL.path))")

        // 恢复：逐字节回到原始内容，备份归档
        let restoreReport = try Replacer.restore(app: built.app, backups: backups)
        check(restoreReport.contains("3 个文件"), "应恢复 3 个文件：\(restoreReport)")
        for (rel, original) in built.originals {
            checkEqual(try built.current(rel), original, "\(rel) 恢复后应与原始逐字节一致")
        }
        try Privilege.run("codesign --verify \(Privilege.shellQuote(built.appURL.path))")
        check(!backups.hasBackup(for: built.app), "恢复后备份应归档")
    }

    runCase("全流程（dat 型）：原地替换不动索引，周边 blob 完好，恢复逐字节还原") {
        let built = try FakeApp.build(.photoshop(lowSlot: 1_000_000, highSlot: 2_000_000))
        defer { FakeApp.remove(built) }
        let backups = BackupStore(root: built.root.appendingPathComponent("backups"))

        let source = built.root.appendingPathComponent("source.png")
        try TestImage.makePatternPNG(width: 900, height: 700).write(to: source)

        let groups = try SplashLocator.locateGroups(for: built.app)
        let group = try require(groups.first { $0.id == "SplashBackground" }, "缺主组")

        // 替换前快照：周边 blob 与 SplashBackground 原始 blob
        let indexBefore = try PhotoshopDat.readIndex(inAppBundle: built.appURL)
        let recBefore = try require(indexBefore.record(named: "SplashBackground"), "记录缺失")
        let blobLowBefore = try PhotoshopDat.readBlob(index: indexBefore, record: recBefore, rtype: 0)
        let blobHighBefore = try PhotoshopDat.readBlob(index: indexBefore, record: recBefore, rtype: 1)
        var neighborBlobs: [String: Data] = [:]
        for name in ["SomeIcon0", "SomeIcon1", "SomeIcon2", "AnotherIcon"] {
            let r = try require(indexBefore.record(named: name), "\(name) 缺失")
            neighborBlobs[name] = try PhotoshopDat.readBlob(index: indexBefore, record: r, rtype: 0)
        }

        let plan = try Replacer.makePlan(app: built.app, group: group, imageURL: source)
        // 两种尺寸的测试图都能放入槽位，索引应保持原样。
        let appliedLines = plan.summary.filter { $0.contains("原地替换") || $0.contains("追加") }
        checkEqual(appliedLines.count, 2, "应有两条回写策略记录：\(plan.summary)")
        check(appliedLines.allSatisfy { $0.contains("原地替换") }, "应走原地替换：\(appliedLines.joined(separator: "；"))")
        checkEqual(plan.copies.count, 2, "应产出两个 dat 副本，不含 idx")

        _ = try Replacer.execute(plan: plan, allowWhenRunning: true, backups: backups)

        // idx 逐字节未变（原地路径连 off/size 都不该动）
        checkEqual(try built.current("IconResources.idx"), built.originals["IconResources.idx"]!, "原地路径 idx 不应改动")
        // dat 总长不变
        checkEqual(try built.current("PSIconsLowRes.dat").count, built.originals["PSIconsLowRes.dat"]!.count, "低清 dat 总长不变")
        checkEqual(try built.current("PSIconsHighRes.dat").count, built.originals["PSIconsHighRes.dat"]!.count, "高清 dat 总长不变")

        // 重新解析：SplashBackground 的 blob 已是新图（尺寸不变、内容变化）
        let indexAfter = try PhotoshopDat.readIndex(inAppBundle: built.appURL)
        let recAfter = try require(indexAfter.record(named: "SplashBackground"), "记录缺失")
        checkEqual(recAfter.offLow, recBefore.offLow, "offLow 不变")
        checkEqual(recAfter.sizeLow, recBefore.sizeLow, "sizeLow 不变")
        let blobLowAfter = try PhotoshopDat.readBlob(index: indexAfter, record: recAfter, rtype: 0)
        let blobHighAfter = try PhotoshopDat.readBlob(index: indexAfter, record: recAfter, rtype: 1)
        checkEqual(PngUtil.dims(from: blobLowAfter)?.w, 766, "新低清宽度")
        checkEqual(PngUtil.dims(from: blobHighAfter)?.w, 1532, "新高清宽度")
        check(blobLowAfter != blobLowBefore, "低清 blob 应为新内容")
        check(blobHighAfter != blobHighBefore, "高清 blob 应为新内容")

        for variant in group.variants {
            let template = try SplashArtwork.templatePNG(for: variant, in: built.app)
            checkEqual(PngUtil.dims(from: template)?.w, variant.width, "DAT 模板宽度")
            checkEqual(PngUtil.dims(from: template)?.h, variant.height, "DAT 模板高度")
            checkEqual(Data(template.suffix(8)), Data([0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82]),
                       "导出的 PNG 应在 IEND 结束")
        }

        // 周边 blob 完好
        for (name, before) in neighborBlobs {
            let r = try require(indexAfter.record(named: name), "\(name) 缺失")
            let after = try PhotoshopDat.readBlob(index: indexAfter, record: r, rtype: 0)
            checkEqual(after, before, "\(name) 的低清 blob 不应被波及")
        }

        // 签名有效，恢复逐字节还原
        try Privilege.run("codesign --verify \(Privilege.shellQuote(built.appURL.path))")
        _ = try Replacer.restore(app: built.app, backups: backups)
        for (rel, original) in built.originals {
            checkEqual(try built.current(rel), original, "\(rel) 恢复后应逐字节一致")
        }
        try Privilege.run("codesign --verify \(Privilege.shellQuote(built.appURL.path))")
    }
}
