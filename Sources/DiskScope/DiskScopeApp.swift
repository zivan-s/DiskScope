import SwiftUI

@main
struct DiskScopeApp: App {
    @StateObject private var model = ScanViewModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 920, minHeight: 620)
        }
        .defaultSize(width: 1180, height: 760)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("选择文件夹…") {
                    model.chooseFolder()
                }
                .keyboardShortcut("o")
            }

            CommandMenu("扫描") {
                Button("重新扫描") {
                    model.rescan()
                }
                .keyboardShortcut("r")
                .disabled(model.selectedFolder == nil || model.isScanning)

                Button("停止扫描") {
                    model.cancelScan()
                }
                .keyboardShortcut(".")
                .disabled(!model.isScanning)
            }
        }
    }
}
