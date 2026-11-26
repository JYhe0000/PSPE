import AppKit
import Core
import SwiftUI
import UniformTypeIdentifiers

struct SplashArtworkPreview: View {
    struct Selection: Identifiable {
        let app: AppInfo
        let variant: SplashVariant

        var id: SplashVariant { variant }
    }

    let selection: Selection
    @Environment(\.dismiss) private var dismiss
    @State private var template: Data?
    @State private var installedImage: NSImage?
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("启动图预览").font(.headline)
                    Text("\(selection.app.name) · \(selection.variant.label)")
                        .foregroundStyle(.secondary)
                }
            }

            Group {
                if let installedImage {
                    artwork(installedImage, label: "当前启动图")
                } else if errorMessage == nil {
                    ProgressView("正在读取启动图…")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))

            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }

            HStack {
                Button(action: exportTemplate) {
                    Label("导出启动图模板…", systemImage: "square.and.arrow.up")
                }
                .help("把当前启动图按原尺寸保存为 PNG")
                .disabled(template == nil)
                Spacer()
                Button("关闭") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 650, height: 500)
        .task { await loadTemplate() }
    }

    private func artwork(_ image: NSImage, label: String) -> some View {
        Image(nsImage: image)
            .resizable()
            .scaledToFit()
            .padding(12)
            .accessibilityLabel(label)
    }

    private func loadTemplate() async {
        let app = selection.app
        let variant = selection.variant
        do {
            let png = try await Task.detached(priority: .userInitiated) {
                try SplashArtwork.templatePNG(for: variant, in: app)
            }.value
            guard !Task.isCancelled else { return }
            installedImage = NSImage(data: png)
            template = png
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = "无法预览启动图。\(error.localizedDescription)"
        }
    }

    private func exportTemplate() {
        guard let template else { return }
        let variant = selection.variant
        let panel = NSSavePanel()
        panel.title = "导出启动图模板"
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "\(variant.id)-\(variant.width)x\(variant.height).png"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try template.write(to: url, options: .atomic)
            errorMessage = nil
        } catch {
            errorMessage = "导出失败。\(error.localizedDescription)"
        }
    }
}
