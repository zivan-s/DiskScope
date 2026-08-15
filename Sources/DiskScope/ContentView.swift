import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var model: ScanViewModel

    var body: some View {
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 210, ideal: 240, max: 290)
        } detail: {
            Group {
                if model.selectedFolder == nil {
                    WelcomeView()
                } else if model.isScanning {
                    ScanProgressView()
                } else if model.isCategoryView {
                    CategoryFilesView()
                } else {
                    FolderDashboardView()
                }
            }
            .navigationTitle(model.currentFolder?.name ?? model.selectedFolder?.lastPathComponent ?? "DiskScope")
            .toolbar {
                ToolbarItem(placement: .navigation) {
                    Button("返回上一级", systemImage: "chevron.left") {
                        model.goToParent()
                    }
                    .disabled(model.currentFolder?.parentURL == nil)
                }

                ToolbarItemGroup(placement: .primaryAction) {
                    if model.selectedFolder != nil && !model.isScanning {
                        Button("AI 智能分析", systemImage: "sparkles") {
                            model.presentAIAnalysis()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.purple)
                        .help("分析所选文件、文件夹或当前文件夹")
                    }
                    if model.isScanning {
                        Button("停止", systemImage: "stop.fill") { model.cancelScan() }
                    } else if model.selectedFolder != nil {
                        Button("重新扫描", systemImage: "arrow.clockwise") { model.rescan() }
                    }
                    Button("选择文件夹", systemImage: "folder.badge.plus") { model.chooseFolder() }
                }
            }
        }
        .searchable(
            text: $model.searchText,
            placement: .toolbar,
            prompt: model.isCategoryView ? "在此类型中搜索文件" : "搜索文件夹名称或路径"
        )
        .sheet(isPresented: $model.showAISheet) {
            AIAnalysisSheet()
                .environmentObject(model)
        }
        .alert("DiskScope", isPresented: Binding(
            get: { model.alertMessage != nil },
            set: { if !$0 { model.alertMessage = nil } }
        )) {
            Button("好") { model.alertMessage = nil }
        } message: {
            Text(model.alertMessage ?? "")
        }
    }
}

private struct WelcomeView: View {
    @EnvironmentObject private var model: ScanViewModel

    var body: some View {
        ContentUnavailableView {
            Label("查看文件夹空间占用", systemImage: "internaldrive")
        } description: {
            Text("选择一个文件夹，快速找出最占空间的子文件夹。\n扫描过程只读，不会移动或删除任何内容。")
        } actions: {
            Button("选择文件夹…") { model.chooseFolder() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
        }
    }
}

private struct SidebarView: View {
    @EnvironmentObject private var model: ScanViewModel

    var body: some View {
        List {
            if model.selectedFolder != nil && !model.isScanning {
                Section("筛选") {
                    SidebarFilterRow(
                        title: "文件夹",
                        icon: "folder.fill",
                        color: .blue,
                        value: model.totalFolderCount.formatted(),
                        selected: model.browserFilter == .folders
                    ) { model.activateBrowserFilter(.folders) }

                    SidebarFilterRow(
                        title: "全部文件",
                        icon: "doc.on.doc",
                        color: .secondary,
                        value: model.totalFileCount.formatted(),
                        selected: model.browserFilter == .allFiles
                    ) { model.activateBrowserFilter(.allFiles) }
                }

                if !model.categorySummaries.isEmpty {
                    Section("文件类型") {
                        ForEach(model.categorySummaries) { summary in
                            SidebarFilterRow(
                                title: summary.category.rawValue,
                                icon: summary.category.icon,
                                color: summary.category.color,
                                value: AppFormatters.bytes(summary.bytes),
                                selected: model.browserFilter == .category(summary.category)
                            ) { model.activateBrowserFilter(.category(summary.category)) }
                        }
                    }
                }

                Section("扫描结果") {
                    LabeledContent("总占用", value: AppFormatters.bytes(model.totalBytes))
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                Divider()
                Toggle("显示隐藏项目", isOn: $model.showHiddenItems)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                if let folder = model.selectedFolder {
                    Label(folder.path, systemImage: "folder")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .help(folder.path)
                }
            }
            .padding(12)
            .background(.bar)
        }
    }
}

private struct SidebarFilterRow: View {
    let title: String
    let icon: String
    let color: Color
    let value: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .foregroundStyle(selected ? Color.white : color)
                    .frame(width: 18)
                Text(title)
                    .fontWeight(selected ? .semibold : .regular)
                Spacer()
                Text(value)
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(selected ? Color.white.opacity(0.85) : Color.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .background(selected ? Color.accentColor : Color.clear, in: RoundedRectangle(cornerRadius: 6))
        .foregroundStyle(selected ? Color.white : Color.primary)
    }
}

private struct ScanProgressView: View {
    @EnvironmentObject private var model: ScanViewModel

    var body: some View {
        VStack(spacing: 18) {
            ProgressView()
                .controlSize(.large)
            Text("正在计算文件夹大小…")
                .font(.title2.weight(.semibold))
            Text("已发现 \(model.progress.fileCount.formatted()) 个文件 · \(AppFormatters.bytes(model.progress.bytes))")
                .foregroundStyle(.secondary)
            if !model.progress.currentName.isEmpty {
                Text(model.progress.currentName)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .frame(maxWidth: 420)
            }
            Button("停止扫描") { model.cancelScan() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.regularMaterial)
    }
}

private struct FolderDashboardView: View {
    @EnvironmentObject private var model: ScanViewModel

    var body: some View {
        VStack(spacing: 0) {
            SummaryHeaderView()
            Divider()
            BreadcrumbView()
            Divider()
            FolderTableView()
            if model.showFiles && !model.isSearchingFolders {
                Divider()
                DirectFilesView()
                    .frame(minHeight: 150, idealHeight: 220, maxHeight: 280)
            }
        }
    }
}

private struct SummaryHeaderView: View {
    @EnvironmentObject private var model: ScanViewModel

    var body: some View {
        let folder = model.currentFolder
        HStack(spacing: 28) {
            MetricView(title: "当前占用", value: AppFormatters.bytes(folder?.totalBytes ?? model.totalBytes), icon: "internaldrive")
            MetricView(title: "子文件夹", value: (folder?.folderCount ?? model.totalFolderCount).formatted(), icon: "folder")
            MetricView(title: "包含文件", value: (folder?.fileCount ?? model.totalFileCount).formatted(), icon: "doc.on.doc")
            Spacer()
            Button("AI 智能分析", systemImage: "sparkles") {
                model.presentAIAnalysis()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .tint(.purple)
            if model.skippedCount > 0 {
                Label("跳过 \(model.skippedCount) 项", systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help("部分项目可能因权限或读取错误而无法统计")
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(.regularMaterial)
    }
}

private struct MetricView: View {
    let title: String
    let value: String
    let icon: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Text(value).font(.title3.weight(.semibold)).monospacedDigit()
            }
        }
    }
}

private struct BreadcrumbView: View {
    @EnvironmentObject private var model: ScanViewModel

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(Array(model.breadcrumbFolders.enumerated()), id: \.element.id) { index, folder in
                    if index > 0 {
                        Image(systemName: "chevron.right")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    Button {
                        model.goToFolder(folder)
                    } label: {
                        Label(folder.name, systemImage: index == 0 ? "externaldrive" : "folder")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(index == model.breadcrumbFolders.count - 1 ? .primary : .secondary)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
        }
    }
}

private struct FolderTableView: View {
    @EnvironmentObject private var model: ScanViewModel

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(model.isSearchingFolders
                     ? "搜索结果 · \(model.visibleFolders.count.formatted()) 个文件夹"
                     : "子文件夹 · \(model.visibleFolders.count.formatted()) 个")
                    .font(.headline)
                Button("打开", systemImage: "arrow.right.circle") {
                    model.openSelectedFolder()
                }
                .disabled(model.selectedFolderID == nil)
                Spacer()
                Toggle("显示当前层文件", isOn: $model.showFiles)
                    .toggleStyle(.checkbox)
                    .disabled(model.isSearchingFolders)
                Picker("排序", selection: $model.sortField) {
                    ForEach(SortField.allCases) { field in
                        Text(field.rawValue).tag(field)
                    }
                }
                .labelsHidden()
                .frame(width: 110)
                Button {
                    model.sortAscending.toggle()
                } label: {
                    Image(systemName: model.sortAscending ? "arrow.up" : "arrow.down")
                }
                .buttonStyle(.borderless)
                .help(model.sortAscending ? "升序" : "降序")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)

            Divider()

            if model.visibleFolders.isEmpty {
                ContentUnavailableView {
                    Label(model.isSearchingFolders ? "没有匹配的文件夹" : "没有子文件夹", systemImage: "folder")
                } description: {
                    if model.isSearchingFolders {
                        Text("请尝试其他名称或路径")
                    } else {
                        Text("可以勾选“显示当前层文件”查看这里的文件")
                    }
                }
            } else {
                Table(model.visibleFolders, selection: $model.selectedFolderID) {
                    TableColumn("文件夹") { folder in
                        HStack(spacing: 8) {
                            Image(systemName: "folder.fill")
                                .foregroundStyle(.blue)
                            HStack {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(folder.name).lineLimit(1)
                                        .foregroundStyle(.primary)
                                    if model.isSearchingFolders {
                                        Text(folder.relativePath)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer()
                                Button {
                                    model.openFolder(folder)
                                } label: {
                                    Image(systemName: "chevron.right")
                                        .font(.caption)
                                }
                                .buttonStyle(.borderless)
                                .help("进入文件夹")
                            }
                            .contentShape(Rectangle())
                        }
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) {
                            model.openFolder(folder)
                        }
                        .contextMenu {
                            Button("进入文件夹") { model.openFolder(folder) }
                            Button("在 Finder 中打开") { model.openFolderInFinder(folder) }
                            Button("在 Finder 中显示") { model.revealFolder(folder) }
                        }
                    }
                    .width(min: 260, ideal: 480)

                    TableColumn("内容") { folder in
                        Text("\(folder.folderCount.formatted()) 个文件夹，\(folder.fileCount.formatted()) 个文件")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) { model.openFolder(folder) }
                    }
                    .width(min: 170, ideal: 210)

                    TableColumn("占比") { folder in
                        FolderShareView(folder: folder)
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) { model.openFolder(folder) }
                    }
                    .width(min: 110, ideal: 150)

                    TableColumn("占用大小") { folder in
                        Text(AppFormatters.bytes(folder.totalBytes))
                            .monospacedDigit()
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) { model.openFolder(folder) }
                    }
                    .width(min: 90, ideal: 110)
                }
                .alternatingRowBackgrounds()
            }
        }
    }
}

private struct FolderShareView: View {
    @EnvironmentObject private var model: ScanViewModel
    let folder: FolderItem

    private var ratio: Double {
        let base = model.isSearchingFolders ? model.totalBytes : (model.currentFolder?.totalBytes ?? model.totalBytes)
        guard base > 0 else { return 0 }
        return min(1, Double(folder.totalBytes) / Double(base))
    }

    var body: some View {
        HStack(spacing: 7) {
            ProgressView(value: ratio)
                .progressViewStyle(.linear)
            Text(ratio, format: .percent.precision(.fractionLength(0)))
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(width: 34, alignment: .trailing)
        }
    }
}

private struct DirectFilesView: View {
    @EnvironmentObject private var model: ScanViewModel

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("当前层文件 · \(model.currentFiles.count.formatted()) 个")
                    .font(.headline)
                Spacer()
                Text("仅显示当前文件夹，不包含子目录")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)

            Table(model.currentFiles, selection: $model.selectedFileID) {
                TableColumn("名称") { item in
                    Label(item.name, systemImage: item.category.icon)
                        .foregroundStyle(item.category.color)
                        .contextMenu {
                            Button("打开") { model.open(item) }
                            Button("在 Finder 中显示") { model.reveal(item) }
                        }
                }
                .width(min: 280, ideal: 520)

                TableColumn("类型") { item in
                    Text(item.category.rawValue).foregroundStyle(.secondary)
                }
                .width(80)

                TableColumn("占用大小") { item in
                    Text(AppFormatters.bytes(item.displaySize))
                        .monospacedDigit()
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(min: 90, ideal: 110)
            }
            .alternatingRowBackgrounds()
            .onTapGesture(count: 2) {
                guard let id = model.selectedFileID,
                      let item = model.currentFiles.first(where: { $0.id == id }) else { return }
                model.reveal(item)
            }
        }
    }
}

private struct CategoryFilesView: View {
    @EnvironmentObject private var model: ScanViewModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                if let category = model.selectedCategory {
                    Image(systemName: category.icon)
                        .font(.title2)
                        .foregroundStyle(category.color)
                } else {
                    Image(systemName: "doc.on.doc")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.activeFileFilterTitle)
                        .font(.title3.weight(.semibold))
                    Text("共 \(model.categoryMatchCount.formatted()) 个，按占用大小排列")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("AI 智能分析", systemImage: "sparkles") {
                    model.presentAIAnalysis()
                }
                .buttonStyle(.borderedProminent)
                .tint(.purple)
                Button("返回文件夹概览", systemImage: "folder") {
                    model.activateBrowserFilter(.folders)
                }
            }
            .padding(16)
            .background(.regularMaterial)

            Divider()

            if model.visibleCategoryFiles.isEmpty {
                ContentUnavailableView.search(text: model.searchText)
            } else {
                Table(model.visibleCategoryFiles, selection: $model.selectedFileID) {
                    TableColumn("文件") { item in
                        HStack(spacing: 8) {
                            Image(systemName: item.category.icon)
                                .foregroundStyle(item.category.color)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.name).lineLimit(1)
                                Text(item.relativePath)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .contextMenu {
                            Button("打开") { model.open(item) }
                            Button("在 Finder 中显示") { model.reveal(item) }
                        }
                    }
                    .width(min: 360, ideal: 620)

                    TableColumn("修改日期") { item in
                        Text(item.modifiedAt.map(AppFormatters.date.string) ?? "—")
                            .foregroundStyle(.secondary)
                    }
                    .width(min: 130, ideal: 150)

                    TableColumn("占用大小") { item in
                        Text(AppFormatters.bytes(item.displaySize))
                            .monospacedDigit()
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .width(min: 90, ideal: 110)
                }
                .alternatingRowBackgrounds()
                .onTapGesture(count: 2) {
                    guard let id = model.selectedFileID,
                          let item = model.visibleCategoryFiles.first(where: { $0.id == id }) else { return }
                    model.reveal(item)
                }
            }

            if model.hasMoreCategoryFiles {
                Divider()
                HStack {
                    Text("为保持流畅，当前显示前 \(model.visibleCategoryFiles.count.formatted()) 个文件")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("再加载 500 个") { model.loadMoreCategoryFiles() }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .background(.bar)
            }
        }
    }
}

private struct AIAnalysisSheet: View {
    @EnvironmentObject private var model: ScanViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("AI 分析", systemImage: "sparkles")
                    .font(.title2.weight(.semibold))
                Spacer()
                Button("关闭") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(18)

            Divider()

            Form {
                Section("分析对象") {
                    LabeledContent("当前选择", value: model.aiTargetTitle)
                }

                Section("LLM 服务") {
                    Picker("服务商", selection: Binding(
                        get: { model.aiProvider },
                        set: { model.selectAIProvider($0) }
                    )) {
                        ForEach(LLMProvider.allCases) { provider in
                            Text(provider.displayName).tag(provider)
                        }
                    }
                    SecureField("API Key", text: $model.aiAPIKey)
                        .textContentType(.password)
                    TextField("API Base URL", text: $model.aiBaseURL)
                        .textContentType(.URL)

                    HStack {
                        if model.availableAIModels.isEmpty {
                            TextField("模型 ID", text: $model.aiModel, prompt: Text("先获取模型或手动填写"))
                        } else {
                            Picker("模型", selection: $model.aiModel) {
                                ForEach(model.availableAIModels) { option in
                                    Text(option.name == option.id ? option.id : "\(option.name) · \(option.id)")
                                        .tag(option.id)
                                }
                            }
                            .labelsHidden()
                        }
                        Button {
                            model.fetchAIModels()
                        } label: {
                            if model.isLoadingAIModels {
                                ProgressView().controlSize(.small)
                            } else {
                                Label("获取模型", systemImage: "arrow.triangle.2.circlepath")
                            }
                        }
                        .disabled(model.isLoadingAIModels || model.aiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    if let message = model.aiModelLoadMessage {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    Text("API Key 按服务商分别保存在 macOS 钥匙串。通用接口需兼容 OpenAI 的 /models 与 /chat/completions。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("文件夹只发送名称、大小和结构摘要；文本文件最多发送前 64 KB，二进制内容不会上传。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if model.isAnalyzingAI {
                    Section {
                        HStack {
                            ProgressView().controlSize(.small)
                            Text("正在分析…")
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                if let error = model.aiError {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                            .textSelection(.enabled)
                    }
                }

                if !model.aiResult.isEmpty {
                    Section("分析结果") {
                        ScrollView {
                            Text(model.aiResult)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                                .padding(.vertical, 4)
                        }
                        .frame(minHeight: 220)
                    }
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack {
                Spacer()
                Button("开始分析", systemImage: "sparkles") {
                    model.runAIAnalysis()
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.isAnalyzingAI || model.aiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 660, height: 720)
    }
}
