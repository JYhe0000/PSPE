import SwiftUI
import AppKit
import Core

struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @State private var isDropTargeted = false
    @State private var showReplaceConfirm = false
    @State private var showRestoreConfirm = false
    @State private var artworkPreview: SplashArtworkPreview.Selection?

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            detail
        }
        .frame(minWidth: 980, minHeight: 640)
        .onAppear { model.refresh() }
        .onChange(of: model.selectedAppID) { _ in
            model.loadSelected()
            model.refreshRuntimeState()
        }
        .sheet(item: $artworkPreview) { selection in
            SplashArtworkPreview(selection: selection)
        }
        .onChange(of: model.replacementRequest) { _ in
            showReplaceConfirm = true
        }
        .sheet(isPresented: $showReplaceConfirm) {
            ReplacementConfirmation(model: model)
        }
        .confirmationDialog(
            "确认恢复原始启动图？",
            isPresented: $showRestoreConfirm,
            titleVisibility: .visible
        ) {
            Button("恢复并重签", role: .destructive) { model.restore() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将把备份中的原始文件写回应用，并对 .app 做 ad-hoc 重签。")
        }
    }

    // MARK: - 侧栏

    private var sidebar: some View {
        List(selection: $model.selectedAppID) {
            Section("Adobe 应用") {
                ForEach(model.entries) { entry in
                    AppRow(entry: entry)
                        .tag(entry.id)
                }
            }
        }
        .listStyle(.sidebar)
        .overlay {
            if model.entries.isEmpty {
                VStack(spacing: 8) {
                    ProgressView()
                    Text("正在扫描已安装的 Adobe 应用…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button {
                    model.refresh()
                } label: {
                    Label("重新扫描", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                Spacer()
                Text("\(model.entries.count) 个应用")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(10)
        }
    }

    // MARK: - 详情

    @ViewBuilder
    private var detail: some View {
        if let entry = model.selectedEntry {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header(entry)
                    if let error = entry.locateError {
                        errorBanner(error)
                    } else {
                        groupPicker
                        HStack(alignment: .top, spacing: 18) {
                            imagePanel
                            variantPanel
                        }
                        actionBar
                        logPanel
                    }
                }
                .padding(24)
            }
            .background(Color(nsColor: .windowBackgroundColor))
        } else {
            VStack(spacing: 10) {
                Image(systemName: "square.stack.3d.up.slash")
                    .font(.system(size: 42))
                    .foregroundStyle(.secondary)
                Text("没有找到可处理的 Adobe 应用")
                    .font(.title3)
                Text("请确认已安装 Photoshop / Premiere Pro / After Effects 等 Adobe 应用。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func header(_ entry: AppModel.AppEntry) -> some View {
        HStack(spacing: 14) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: entry.app.url.path))
                .resizable()
                .frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(entry.app.name)
                        .font(.title2.weight(.semibold))
                    Text("v\(entry.app.version)")
                        .font(.caption)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.secondary.opacity(0.15)))
                }
                Text(entry.app.url.path)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                if model.selectedRunning {
                    Label("正在运行", systemImage: "circle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                if model.selectedHasBackup {
                    Label("已有原始备份", systemImage: "checkmark.seal")
                        .font(.caption)
                        .foregroundStyle(.green)
                }
            }
        }
    }

    private var groupPicker: some View {
        HStack(spacing: 10) {
            Text("启动画面")
                .font(.headline)
            Picker("", selection: Binding(
                get: { model.selectedGroupID ?? "" },
                set: { model.selectGroup($0) }
            )) {
                ForEach(model.groups) { group in
                    Text(groupLabel(group)).tag(group.id)
                }
            }
            .labelsHidden()
            .frame(maxWidth: 340)
            Spacer()
            if let size = model.sourceImageDimensions {
                Text("源图 \(size.w)×\(size.h)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var imagePanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("替换图片")
                .font(.headline)
            ZStack {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(
                        isDropTargeted ? Color.accentColor : Color.secondary.opacity(0.35),
                        style: StrokeStyle(lineWidth: 1.5, dash: [7, 5])
                    )
                    .background(
                        RoundedRectangle(cornerRadius: 12)
                            .fill(isDropTargeted ? Color.accentColor.opacity(0.08) : Color.clear)
                    )

                VStack(spacing: 8) {
                    Image(systemName: "photo.badge.plus")
                        .font(.system(size: 30))
                    Text(isDropTargeted ? "松开后预览替换效果" : "拖入图片，或点击选择")
                        .font(.callout)
                    Text("支持 PNG / JPEG / HEIC 等")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(height: 220)
            .contentShape(Rectangle())
            .onTapGesture { model.chooseImage() }
            .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                model.acceptDrop(providers)
            }

            HStack {
                Button {
                    model.chooseImage()
                } label: {
                    Label("选择图片…", systemImage: "folder")
                }
                if let url = model.sourceImage {
                    Text(url.lastPathComponent)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        }
        .frame(width: 300)
        .disabled(model.isBusy)
    }

    private var variantPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("当前启动图")
                    .font(.headline)
                Spacer()
                if let group = model.currentGroup {
                    Text("\(group.variants.count) 个")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if let app = model.selectedEntry?.app, let group = model.currentGroup {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 12)], spacing: 12) {
                    ForEach(group.variants, id: \.self) { variant in
                        VariantCard(app: app, variant: variant, revision: model.artworkRevision) {
                            artworkPreview = .init(app: app, variant: variant)
                        }
                        .disabled(model.isBusy)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var actionBar: some View {
        HStack(spacing: 12) {
            if model.selectedRunning {
                Label("应用正在运行，替换前请先退出", systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
                Toggle("强制替换", isOn: $model.forceWhileRunning)
                    .toggleStyle(.checkbox)
                    .font(.callout)
            }

            Spacer()

            if model.selectedHasBackup {
                Button {
                    model.revealBackupFolder()
                } label: {
                    Label("查看备份", systemImage: "archivebox")
                }
            }

            Button {
                showRestoreConfirm = true
            } label: {
                Label("恢复原始", systemImage: "arrow.uturn.backward")
            }
            .disabled(!model.canRestore)

            Button {
                model.refreshRuntimeState()
                showReplaceConfirm = true
            } label: {
                Label("预览替换效果", systemImage: "eye")
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.isBusy || model.sourceImage == nil)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(alignment: .topTrailing) {
            if model.isBusy {
                ProgressView()
                    .controlSize(.small)
                    .padding(12)
            }
        }
    }

    private var logPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("操作记录")
                    .font(.headline)
                Spacer()
                Button("清空") { model.clearLog() }
                    .buttonStyle(.borderless)
                    .disabled(model.log.isEmpty)
            }

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(model.log) { line in
                            LogRow(line: line)
                                .id(line.id)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 120)
                .onChange(of: model.log.count) { _ in
                    if let last = model.log.last {
                        withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                }
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color(nsColor: .textBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color.secondary.opacity(0.2))
            )
        }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 4) {
                Text("未能定位启动图")
                    .font(.headline)
                Text(message)
                    .font(.callout)
                    .textSelection(.enabled)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.08)))
    }

    private func groupLabel(_ group: SplashGroup) -> String {
        var tags: [String] = []
        if group.isBeta { tags.append("Beta") }
        if group.isExtra { tags.append("附加") }
        let suffix = tags.isEmpty ? "" : "（\(tags.joined(separator: "、"))）"
        return "\(group.id)\(suffix)"
    }

}

// MARK: - 子视图

private struct AppRow: View {
    let entry: AppModel.AppEntry

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: entry.app.url.path))
                .resizable()
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.app.name)
                    .font(.body.weight(.medium))
                HStack(spacing: 6) {
                    Text("v\(entry.app.version)")
                    if entry.locateError != nil {
                        Text("未识别启动图")
                            .foregroundStyle(.orange)
                    } else {
                        Text("\(entry.groups.count) 组")
                    }
                    if entry.hasBackup {
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundStyle(.green)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

private struct VariantCard: View {
    let app: AppInfo
    let variant: SplashVariant
    let revision: UUID
    let showPreview: () -> Void
    @State private var image: NSImage?
    @State private var failed = false

    private struct ArtworkKey: Hashable {
        let app: AppInfo
        let variant: SplashVariant
        let revision: UUID
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Group {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .accessibilityLabel("当前启动图")
                } else if failed {
                    Label("无法读取启动图", systemImage: "exclamationmark.triangle")
                        .font(.caption)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 145)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))

            Text(variant.label)
                .font(.callout.weight(.medium))
            Text("当前资源 · \(variant.byteSize.formatted(.byteCount(style: .file)))")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button(action: showPreview) {
                Label("查看大图与导出", systemImage: "arrow.up.left.and.arrow.down.right")
            }
            .help("查看当前启动图，也可以导出 PNG 模板")
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color.secondary.opacity(0.18))
        )
        .task(id: ArtworkKey(app: app, variant: variant, revision: revision)) {
            image = nil
            failed = false
            do {
                let png = try await Task.detached(priority: .userInitiated) { [app, variant] in
                    try SplashArtwork.templatePNG(for: variant, in: app)
                }.value
                guard !Task.isCancelled else { return }
                image = NSImage(data: png)
                failed = image == nil
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }
}

private struct LogRow: View {
    let line: AppModel.LogLine

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(Self.timeFormatter.string(from: line.date))
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.secondary)
            Image(systemName: icon)
                .font(.caption)
                .foregroundStyle(color)
            Text(line.text)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var icon: String {
        switch line.level {
        case .info: return "info.circle"
        case .success: return "checkmark.circle"
        case .error: return "xmark.octagon"
        }
    }

    private var color: Color {
        switch line.level {
        case .info: return .secondary
        case .success: return .green
        case .error: return .red
        }
    }
}
