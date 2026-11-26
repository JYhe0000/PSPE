import SwiftUI
import Core

@main
struct PSPEApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup("pspe — Adobe 启动图替换工具") {
            ContentView()
                .environmentObject(model)
        }
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .appInfo) {
                Button("重新扫描应用") { model.refresh() }
                    .keyboardShortcut("r")
                Divider()
            }
        }
    }
}
