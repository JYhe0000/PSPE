import AppKit
import Core
import SwiftUI

struct ReplacementConfirmation: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var selection: SplashVariant?

    private var selectedPreview: AppModel.PreviewItem? {
        model.previews.first { $0.variant == selection } ?? model.previews.last
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("确定替换启动图吗？")
                .font(.title2.weight(.semibold))

            if let app = model.selectedEntry?.app, let group = model.currentGroup {
                Text("\(app.name) · \(group.id) · \(group.variants.count) 个尺寸")
                    .foregroundStyle(.secondary)
            }

            HStack {
                Text("替换后的效果").font(.headline)
                Spacer()
                Picker("预览尺寸", selection: Binding(
                    get: { selectedPreview?.variant },
                    set: { selection = $0 }
                )) {
                    ForEach(model.previews, id: \.variant) { preview in
                        Text(preview.variant.label).tag(Optional(preview.variant))
                    }
                }
                .fixedSize()
            }

            Group {
                if let url = selectedPreview?.fileURL, let image = NSImage(contentsOf: url) {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .padding(12)
                        .accessibilityLabel("替换后的启动图")
                } else {
                    Label(selectedPreview?.error ?? "无法生成替换预览", systemImage: "exclamationmark.triangle")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))

            if let failure = model.previews.first(where: { $0.error != nil }) {
                Text("\(failure.variant.label) 生成失败。请选择另一张图片后重试。")
                    .foregroundStyle(.red)
            } else if model.selectedRunning, !model.forceWhileRunning {
                HStack {
                    Text("请先退出目标应用，再确认替换。")
                    Spacer()
                    Button("重新检查") { model.refreshRuntimeState() }
                }
            } else {
                Text("确认后将替换整组尺寸、备份原始文件，系统可能要求管理员授权。")
                    .foregroundStyle(.secondary)
            }

            HStack {
                Spacer()
                Button("取消") {
                    model.discardImage()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Button("确认替换") {
                    model.replace()
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(!model.canReplace)
            }
        }
        .padding(22)
        .frame(width: 660, height: 510)
        .interactiveDismissDisabled()
    }
}
