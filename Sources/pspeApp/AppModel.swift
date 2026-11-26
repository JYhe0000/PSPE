import Foundation
import AppKit
import Core
import UniformTypeIdentifiers

/// GUI 状态与操作编排。
@MainActor
final class AppModel: ObservableObject {
    // MARK: - 模型

    struct AppEntry: Identifiable {
        let app: AppInfo
        let groups: [SplashGroup]
        let locateError: String?
        var hasBackup: Bool

        var id: String { app.url.path }
        var isRunning: Bool { Replacer.isAppRunning(app) }
        var primaryGroup: SplashGroup? {
            locateError == nil ? SplashLocator.defaultGroup(from: groups) : nil
        }
    }

    struct PreviewItem: Identifiable {
        let variant: SplashVariant
        let fileURL: URL?
        let error: String?
        var id: String { variant.id }
    }

    struct LogLine: Identifiable {
        enum Level { case info, success, error }
        let id = UUID()
        let level: Level
        let text: String
        let date = Date()
    }

    // MARK: - 已发布状态

    @Published private(set) var entries: [AppEntry] = []
    @Published var selectedAppID: String?
    @Published private(set) var groups: [SplashGroup] = []
    @Published var selectedGroupID: String?
    @Published private(set) var previews: [PreviewItem] = []
    @Published private(set) var sourceImage: URL?
    @Published private(set) var sourceImageDimensions: (w: Int, h: Int)?
    @Published private(set) var artworkRevision = UUID()
    @Published private(set) var replacementRequest = UUID()
    @Published private(set) var isBusy = false
    @Published private(set) var log: [LogLine] = []
    @Published var forceWhileRunning = false
    @Published private(set) var selectedRunning = false
    @Published private(set) var selectedHasBackup = false

    /// 已加载到详情区的应用，避免 selection 变化时重复做重活。
    private var loadedAppID: String?
    private var previewDir: URL?
    private var importedImageDir: URL?
    private let backups = BackupStore()

    // MARK: - 派生状态

    var selectedEntry: AppEntry? {
        entries.first { $0.id == selectedAppID }
    }

    var currentGroup: SplashGroup? {
        groups.first { $0.id == selectedGroupID }
    }

    var canReplace: Bool {
        !isBusy && sourceImage != nil && !previews.isEmpty && previews.allSatisfy { $0.fileURL != nil }
            && (forceWhileRunning || !selectedRunning)
    }

    var canRestore: Bool {
        !isBusy && selectedHasBackup && !selectedRunning
    }

    // MARK: - 应用列表

    func refresh() {
        artworkRevision = UUID()
        entries = AppDiscovery.discoverApps().map { app in
            do {
                let groups = try SplashLocator.locateGroups(for: app)
                return AppEntry(app: app, groups: groups, locateError: nil, hasBackup: backups.hasBackup(for: app))
            } catch {
                return AppEntry(app: app, groups: [], locateError: "\(error)", hasBackup: backups.hasBackup(for: app))
            }
        }

        if entries.isEmpty {
            selectedAppID = nil
            loadedAppID = nil
            groups = []
            selectedGroupID = nil
            previews = []
            selectedRunning = false
            selectedHasBackup = false
            return
        }
        if selectedAppID == nil || !entries.contains(where: { $0.id == selectedAppID }) {
            selectedAppID = entries[0].id
        }
        loadSelected(force: true)
    }

    /// 选中应用后加载其启动图分组。
    func loadSelected(force: Bool = false) {
        guard let entry = selectedEntry else {
            loadedAppID = nil
            groups = []
            selectedGroupID = nil
            previews = []
            selectedRunning = false
            selectedHasBackup = false
            return
        }
        if !force, loadedAppID == entry.id { return }

        let previousGroup = loadedAppID == entry.id ? selectedGroupID : nil
        loadedAppID = entry.id
        groups = entry.groups
        selectedGroupID = entry.groups.first { $0.id == previousGroup }?.id
            ?? SplashLocator.defaultGroup(from: entry.groups)?.id
        selectedRunning = entry.isRunning
        selectedHasBackup = backups.hasBackup(for: entry.app)
        regeneratePreviews()
    }

    func refreshRuntimeState() {
        guard let entry = selectedEntry else { return }
        selectedRunning = entry.isRunning
        selectedHasBackup = backups.hasBackup(for: entry.app)
    }

    func selectGroup(_ id: String) {
        guard selectedGroupID != id else { return }
        selectedGroupID = id
        regeneratePreviews()
    }

    // MARK: - 选图 / 预览

    func chooseImage() {
        let panel = NSOpenPanel()
        panel.title = "选择要作为启动图的图片"
        panel.prompt = "使用此图片"
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            setImage(url)
        }
    }

    func setImage(_ url: URL) {
        guard !isBusy, currentGroup != nil else { return }
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("pspe-import-\(UUID())", isDirectory: true)
        let copy = dir.appendingPathComponent(url.lastPathComponent)
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: false)
            try fm.copyItem(at: url.resolvingSymlinksInPath(), to: copy)
            guard let dims = imageDimensions(of: copy) else { throw ImageFit.ImageError.cannotDecode }
            discardImage()
            importedImageDir = dir
            sourceImage = copy
            sourceImageDimensions = dims
            regeneratePreviews()
            refreshRuntimeState()
            replacementRequest = UUID()
        } catch {
            try? fm.removeItem(at: dir)
            append(.error, "无法读取图片 \(url.lastPathComponent)。\(error)")
        }
    }

    func discardImage() {
        guard !isBusy else { return }
        if let dir = importedImageDir { try? FileManager.default.removeItem(at: dir) }
        importedImageDir = nil
        sourceImage = nil
        sourceImageDimensions = nil
        regeneratePreviews()
    }

    func acceptDrop(_ providers: [NSItemProvider]) -> Bool {
        guard !isBusy, let provider = providers.first(where: {
            $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
        }) else { return false }

        let appID = selectedAppID
        let groupID = selectedGroupID
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            var url: URL?
            if let data = item as? Data {
                url = URL(dataRepresentation: data, relativeTo: nil)
            } else if let itemURL = item as? URL {
                url = itemURL
            } else if let string = item as? String {
                url = URL(fileURLWithPath: string)
            }
            guard let url else { return }
            Task { @MainActor in
                guard self.selectedAppID == appID, self.selectedGroupID == groupID else { return }
                guard let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .image) else {
                    self.append(.error, "拖入的文件不是图片：\(url.lastPathComponent)")
                    return
                }
                self.setImage(url)
            }
        }
        return true
    }

    /// 按当前组内每个变体的目标尺寸生成预览。
    func regeneratePreviews() {
        if let old = previewDir { try? FileManager.default.removeItem(at: old) }
        previewDir = nil

        guard let image = sourceImage, let group = currentGroup else {
            previews = []
            return
        }
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pspe-ui-preview", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        previewDir = dir

        previews = group.variants.map { variant in
            let out = dir.appendingPathComponent("\(UUID()).png")
            do {
                _ = try ImageFit.coverCropPNG(
                    sourceURL: image, width: variant.width, height: variant.height, outURL: out
                )
                return PreviewItem(variant: variant, fileURL: out, error: nil)
            } catch {
                return PreviewItem(variant: variant, fileURL: nil, error: "\(error)")
            }
        }
    }

    // MARK: - 替换 / 恢复

    func replace() {
        guard canReplace, let entry = selectedEntry, let group = currentGroup, let image = sourceImage else { return }
        let app = entry.app
        let allowRunning = forceWhileRunning
        isBusy = true
        append(.info, "开始替换：\(app.name) · \(group.id)")

        Task.detached(priority: .userInitiated) {
            do {
                let plan = try Replacer.makePlan(app: app, group: group, imageURL: image)
                let report = try Replacer.execute(plan: plan, allowWhenRunning: allowRunning)
                await MainActor.run {
                    self.isBusy = false
                    self.append(.success, report)
                    self.discardImage()
                    self.refresh()
                }
            } catch {
                await MainActor.run {
                    self.isBusy = false
                    self.append(.error, "替换失败：\(error)")
                    self.refreshRuntimeState()
                }
            }
        }
    }

    func restore() {
        guard let entry = selectedEntry else { return }
        let app = entry.app
        isBusy = true
        append(.info, "开始恢复原始启动图：\(app.name)")

        Task.detached(priority: .userInitiated) {
            do {
                let report = try Replacer.restore(app: app)
                await MainActor.run {
                    self.isBusy = false
                    self.append(.success, report)
                    self.refresh()
                }
            } catch {
                await MainActor.run {
                    self.isBusy = false
                    self.append(.error, "恢复失败：\(error)")
                    self.refreshRuntimeState()
                }
            }
        }
    }

    // MARK: - 日志与工具

    func append(_ level: LogLine.Level, _ text: String) {
        log.append(LogLine(level: level, text: text))
        if log.count > 200 { log.removeFirst(log.count - 200) }
    }

    func clearLog() { log.removeAll() }

    func revealBackupFolder() {
        guard let entry = selectedEntry else { return }
        let dir = backups.backupDir(for: entry.app)
        guard FileManager.default.fileExists(atPath: dir.path) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([dir])
    }

    private func imageDimensions(of url: URL) -> (w: Int, h: Int)? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        return (w, h)
    }

}
