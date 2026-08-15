import AppKit
import Foundation
import SwiftUI

@MainActor
final class ScanViewModel: ObservableObject {
    @Published var selectedFolder: URL?
    @Published private(set) var currentFolderURL: URL?
    @Published private(set) var visibleFolders: [FolderItem] = []
    @Published private(set) var currentFiles: [FileItem] = []
    @Published private(set) var categorySummaries: [CategorySummary] = []
    @Published private(set) var totalBytes: Int64 = 0
    @Published private(set) var logicalBytes: Int64 = 0
    @Published private(set) var largestFileSize: Int64 = 0
    @Published private(set) var totalFileCount = 0
    @Published private(set) var totalFolderCount = 0
    @Published var isScanning = false
    @Published var progress = ScanProgress(fileCount: 0, bytes: 0, currentName: "")
    @Published var searchText = "" {
        didSet {
            if browserFilter == .folders {
                scheduleFolderRowsUpdate(debounce: true)
            } else {
                scheduleCategoryRowsUpdate(debounce: true)
            }
        }
    }
    @Published var sortField: SortField = .size {
        didSet { scheduleFolderRowsUpdate() }
    }
    @Published var sortAscending = false {
        didSet { scheduleFolderRowsUpdate() }
    }
    @Published var showHiddenItems = true {
        didSet {
            scheduleFolderRowsUpdate()
            if browserFilter != .folders { scheduleCategoryRowsUpdate() }
        }
    }
    @Published var showFiles = false {
        didSet { scheduleFolderRowsUpdate() }
    }
    @Published var selectedFolderID: FolderItem.ID?
    @Published var selectedFileID: FileItem.ID?
    @Published private(set) var browserFilter: BrowserFilter = .folders
    @Published private(set) var selectedCategory: FileCategory?
    @Published private(set) var visibleCategoryFiles: [FileItem] = []
    @Published private(set) var categoryMatchCount = 0
    @Published var showAISheet = false
    @Published var aiAPIKey = ""
    @Published private(set) var aiProvider: LLMProvider = .openAI
    @Published var aiBaseURL = LLMProvider.openAI.defaultBaseURL
    @Published var aiModel = "gpt-5.6-luna"
    @Published private(set) var availableAIModels: [LLMModelOption] = []
    @Published private(set) var isLoadingAIModels = false
    @Published private(set) var aiModelLoadMessage: String?
    @Published private(set) var isAnalyzingAI = false
    @Published private(set) var aiResult = ""
    @Published private(set) var aiError: String?
    @Published var skippedCount = 0
    @Published var scanDuration: TimeInterval = 0
    @Published var alertMessage: String?

    private var allFolders: [FolderItem] = []
    private var allFiles: [FileItem] = []
    private var folderByURL: [URL: FolderItem] = [:]
    private var fileByURL: [URL: FileItem] = [:]
    private var foldersByParent: [URL: [FolderItem]] = [:]
    private var filesByParent: [URL: [FileItem]] = [:]
    private var filesByCategory: [FileCategory: [FileItem]] = [:]
    private var categoryDisplayLimit = 500
    private var scanTask: Task<Void, Never>?
    private var filterTask: Task<Void, Never>?
    private var filterGeneration = 0

    init() {
        let savedProvider = UserDefaults.standard.string(forKey: "llm-provider")
            .flatMap(LLMProvider.init(rawValue:)) ?? .openAI
        aiProvider = savedProvider
        aiAPIKey = APIKeyStore.load(provider: savedProvider)
        aiBaseURL = UserDefaults.standard.string(forKey: "llm-base-\(savedProvider.rawValue)")
            ?? savedProvider.defaultBaseURL
        aiModel = UserDefaults.standard.string(forKey: "llm-model-\(savedProvider.rawValue)")
            ?? savedProvider.defaultModel
    }

    var currentFolder: FolderItem? {
        guard let currentFolderURL else { return nil }
        return folderByURL[currentFolderURL]
    }

    var breadcrumbFolders: [FolderItem] {
        guard var cursor = currentFolder else { return [] }
        var result = [cursor]
        while let parentURL = cursor.parentURL, let parent = folderByURL[parentURL] {
            result.append(parent)
            cursor = parent
        }
        return result.reversed()
    }

    var isSearchingFolders: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var isCategoryView: Bool { browserFilter != .folders }

    var activeFileFilterTitle: String {
        switch browserFilter {
        case .folders: "文件夹"
        case .allFiles: "全部文件"
        case let .category(category): "\(category.rawValue)文件"
        }
    }

    var hasMoreCategoryFiles: Bool {
        visibleCategoryFiles.count < categoryMatchCount
    }

    var aiTargetTitle: String {
        if let selectedFileID, let file = fileByURL[selectedFileID] { return file.name }
        if let selectedFolderID, let folder = folderByURL[selectedFolderID] { return folder.name }
        return currentFolder?.name ?? "当前文件夹"
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.title = "选择要分析的文件夹"
        panel.prompt = "开始扫描"
        panel.message = "DiskScope 将汇总每个文件夹的空间占用，不会修改任何文件。"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false

        guard panel.runModal() == .OK, let folder = panel.url else { return }
        startScan(folder: folder)
    }

    func startScan(folder: URL) {
        cancelScan()
        cancelFiltering()
        let rootURL = folder.standardizedFileURL
        selectedFolder = rootURL
        currentFolderURL = nil
        allFolders = []
        allFiles = []
        folderByURL = [:]
        fileByURL = [:]
        foldersByParent = [:]
        filesByParent = [:]
        filesByCategory = [:]
        visibleFolders = []
        currentFiles = []
        categorySummaries = []
        selectedCategory = nil
        browserFilter = .folders
        visibleCategoryFiles = []
        totalBytes = 0
        logicalBytes = 0
        largestFileSize = 0
        totalFileCount = 0
        totalFolderCount = 0
        progress = ScanProgress(fileCount: 0, bytes: 0, currentName: "")
        skippedCount = 0
        scanDuration = 0
        searchText = ""
        showFiles = false
        isScanning = true

        scanTask = Task { [weak self] in
            guard let self else { return }
            let hasScopedAccess = rootURL.startAccessingSecurityScopedResource()
            defer {
                if hasScopedAccess { rootURL.stopAccessingSecurityScopedResource() }
            }

            do {
                let result = try await DirectoryScanner.scan(folder: rootURL) { progress in
                    await MainActor.run {
                        self.progress = progress
                    }
                }
                guard !Task.isCancelled else { return }
                self.install(result: result, rootURL: rootURL)
            } catch is CancellationError {
                self.isScanning = false
            } catch {
                self.isScanning = false
                self.alertMessage = "无法完成扫描：\(error.localizedDescription)"
            }
        }
    }

    private func install(result: ScanResult, rootURL: URL) {
        allFolders = result.folders
        allFiles = result.items
        folderByURL = result.folderByURL
        fileByURL = result.fileByURL
        foldersByParent = result.foldersByParent
        filesByParent = result.filesByParent
        filesByCategory = result.filesByCategory

        categorySummaries = result.categorySummaries
        totalBytes = result.totalBytes
        logicalBytes = result.logicalBytes
        largestFileSize = result.largestFileSize
        totalFileCount = result.items.count
        totalFolderCount = max(0, result.folders.count - 1)
        skippedCount = result.skippedCount
        scanDuration = result.duration
        currentFolderURL = rootURL
        isScanning = false
        scheduleFolderRowsUpdate()
    }

    func rescan() {
        guard let selectedFolder else { return }
        startScan(folder: selectedFolder)
    }

    func cancelScan() {
        scanTask?.cancel()
        scanTask = nil
        isScanning = false
    }

    func openFolder(_ folder: FolderItem) {
        browserFilter = .folders
        selectedCategory = nil
        searchText = ""
        currentFolderURL = folder.url
        selectedFolderID = nil
        selectedFileID = nil
        scheduleFolderRowsUpdate()
    }

    func goToFolder(_ folder: FolderItem) {
        openFolder(folder)
    }

    func goToRoot() {
        guard let selectedFolder, let root = folderByURL[selectedFolder] else { return }
        openFolder(root)
    }

    func openSelectedFolder() {
        guard let selectedFolderID, let folder = folderByURL[selectedFolderID] else { return }
        openFolder(folder)
    }

    func showFolderOverview() {
        browserFilter = .folders
        selectedCategory = nil
        selectedFileID = nil
        searchText = ""
        scheduleFolderRowsUpdate()
    }

    func showCategory(_ category: FileCategory) {
        browserFilter = .category(category)
        selectedCategory = category
        visibleCategoryFiles = []
        categoryMatchCount = 0
        selectedFolderID = nil
        selectedFileID = nil
        categoryDisplayLimit = 500
        searchText = ""
        scheduleCategoryRowsUpdate()
    }

    func showAllFiles() {
        browserFilter = .allFiles
        selectedCategory = nil
        visibleCategoryFiles = []
        categoryMatchCount = 0
        selectedFolderID = nil
        selectedFileID = nil
        categoryDisplayLimit = 500
        searchText = ""
        scheduleCategoryRowsUpdate()
    }

    func activateBrowserFilter(_ filter: BrowserFilter) {
        switch filter {
        case .folders:
            showFolderOverview()
            goToRoot()
        case .allFiles:
            showAllFiles()
        case let .category(category):
            showCategory(category)
        }
    }

    func loadMoreCategoryFiles() {
        categoryDisplayLimit += 500
        scheduleCategoryRowsUpdate()
    }

    func goToParent() {
        guard let parentURL = currentFolder?.parentURL, let parent = folderByURL[parentURL] else { return }
        openFolder(parent)
    }

    func reveal(_ item: FileItem) {
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    func open(_ item: FileItem) {
        NSWorkspace.shared.open(item.url)
    }

    func revealFolder(_ folder: FolderItem) {
        NSWorkspace.shared.activateFileViewerSelecting([folder.url])
    }

    func openFolderInFinder(_ folder: FolderItem) {
        NSWorkspace.shared.open(folder.url)
    }

    func presentAIAnalysis() {
        aiResult = ""
        aiError = nil
        showAISheet = true
    }

    func selectAIProvider(_ provider: LLMProvider) {
        saveCurrentAIConfiguration()
        aiProvider = provider
        UserDefaults.standard.set(provider.rawValue, forKey: "llm-provider")
        aiAPIKey = APIKeyStore.load(provider: provider)
        aiBaseURL = UserDefaults.standard.string(forKey: "llm-base-\(provider.rawValue)")
            ?? provider.defaultBaseURL
        aiModel = UserDefaults.standard.string(forKey: "llm-model-\(provider.rawValue)")
            ?? provider.defaultModel
        availableAIModels = []
        aiModelLoadMessage = nil
    }

    func fetchAIModels() {
        guard !isLoadingAIModels else { return }
        isLoadingAIModels = true
        aiModelLoadMessage = nil
        saveCurrentAIConfiguration()
        let provider = aiProvider
        let key = aiAPIKey
        let baseURL = aiBaseURL

        Task { [weak self] in
            guard let self else { return }
            do {
                let models = try await LLMAnalysisService.fetchModels(
                    provider: provider,
                    apiKey: key,
                    baseURL: baseURL
                )
                self.availableAIModels = models
                if self.aiModel.isEmpty || !models.contains(where: { $0.id == self.aiModel }) {
                    self.aiModel = models.first?.id ?? ""
                }
                self.aiModelLoadMessage = "已获取 \(models.count) 个模型"
            } catch {
                self.aiModelLoadMessage = error.localizedDescription
            }
            self.isLoadingAIModels = false
        }
    }

    private func saveCurrentAIConfiguration() {
        try? APIKeyStore.save(aiAPIKey, provider: aiProvider)
        UserDefaults.standard.set(aiBaseURL, forKey: "llm-base-\(aiProvider.rawValue)")
        UserDefaults.standard.set(aiModel, forKey: "llm-model-\(aiProvider.rawValue)")
    }

    func runAIAnalysis() {
        guard !isAnalyzingAI else { return }
        aiError = nil
        aiResult = ""

        do {
            try APIKeyStore.save(aiAPIKey, provider: aiProvider)
        } catch {
            aiError = error.localizedDescription
            return
        }
        saveCurrentAIConfiguration()

        let selectedFile = selectedFileID.flatMap { fileByURL[$0] }
        let selectedFolder = selectedFolderID.flatMap { folderByURL[$0] } ?? currentFolder
        isAnalyzingAI = true

        Task { [weak self] in
            guard let self else { return }
            do {
                let context: String
                if let selectedFile {
                    context = await AIContextBuilder.fileContext(selectedFile)
                } else if let selectedFolder {
                    context = self.folderAnalysisContext(selectedFolder)
                } else {
                    throw AIAnalysisError.api("请先选择文件或文件夹")
                }
                let result = try await LLMAnalysisService.analyze(
                    provider: self.aiProvider,
                    apiKey: self.aiAPIKey,
                    baseURL: self.aiBaseURL,
                    model: self.aiModel,
                    context: context
                )
                self.aiResult = result
            } catch {
                self.aiError = error.localizedDescription
            }
            self.isAnalyzingAI = false
        }
    }

    private func folderAnalysisContext(_ folder: FolderItem) -> String {
        let childFolders = (foldersByParent[folder.url] ?? []).sorted { $0.totalBytes > $1.totalBytes }
        let directFiles = (filesByParent[folder.url] ?? []).sorted { $0.displaySize > $1.displaySize }
        var lines = [
            "分析对象：文件夹",
            "名称：\(folder.name)",
            "相对路径：\(folder.relativePath.isEmpty ? "." : folder.relativePath)",
            "总占用：\(AppFormatters.bytes(folder.totalBytes))",
            "直接占用：\(AppFormatters.bytes(folder.directBytes))",
            "包含：\(folder.folderCount) 个子文件夹，\(folder.fileCount) 个文件",
            "下面仅发送名称、数量和大小摘要，不发送子文件夹内的文件内容。",
            "",
            "最大的直接子文件夹："
        ]
        if childFolders.isEmpty {
            lines.append("（无）")
        } else {
            lines.append(contentsOf: childFolders.prefix(30).map {
                "- \($0.name)：\(AppFormatters.bytes($0.totalBytes))，\($0.fileCount) 个文件"
            })
        }
        lines.append("\n当前层最大的文件：")
        if directFiles.isEmpty {
            lines.append("（无）")
        } else {
            lines.append(contentsOf: directFiles.prefix(30).map {
                "- \($0.name)：\(AppFormatters.bytes($0.displaySize))，类型 \($0.category.rawValue)"
            })
        }
        return lines.joined(separator: "\n")
    }

    private func cancelFiltering() {
        filterTask?.cancel()
        filterTask = nil
        filterGeneration += 1
    }

    private func scheduleFolderRowsUpdate(debounce: Bool = false) {
        cancelFiltering()
        let generation = filterGeneration
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let currentURL = currentFolderURL
        let folderSource = query.isEmpty
            ? (currentURL.flatMap { foldersByParent[$0] } ?? [])
            : allFolders
        let fileSource = showFiles && query.isEmpty
            ? (currentURL.flatMap { filesByParent[$0] } ?? [])
            : []
        let includeHidden = showHiddenItems
        let field = sortField
        let ascending = sortAscending

        filterTask = Task { [weak self] in
            if debounce {
                do {
                    try await Task.sleep(for: .milliseconds(140))
                } catch {
                    return
                }
            }

            let worker = Task.detached(priority: .userInitiated) {
                let folders = Self.prepareFolders(
                    folderSource,
                    query: query,
                    includeHidden: includeHidden,
                    sortField: field,
                    ascending: ascending
                )
                let files = fileSource
                    .filter { includeHidden || !$0.isHidden }
                    .sorted { $0.displaySize > $1.displaySize }
                return (folders, files)
            }
            let output = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }

            guard let self, !Task.isCancelled, generation == self.filterGeneration else { return }
            self.visibleFolders = output.0
            self.currentFiles = output.1
        }
    }

    private func scheduleCategoryRowsUpdate(debounce: Bool = false) {
        cancelFiltering()
        let generation = filterGeneration
        let source: [FileItem]
        switch browserFilter {
        case .folders:
            return
        case .allFiles:
            source = allFiles
        case let .category(category):
            source = filesByCategory[category] ?? []
        }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let includeHidden = showHiddenItems
        let limit = categoryDisplayLimit

        filterTask = Task { [weak self] in
            if debounce {
                do { try await Task.sleep(for: .milliseconds(140)) }
                catch { return }
            }
            let worker = Task.detached(priority: .userInitiated) {
                let matches = source.filter { item in
                    (includeHidden || !item.isHidden) &&
                    (query.isEmpty || item.relativePath.localizedCaseInsensitiveContains(query))
                }
                return (Array(matches.prefix(limit)), matches.count)
            }
            let output = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard let self, !Task.isCancelled, generation == self.filterGeneration else { return }
            self.visibleCategoryFiles = output.0
            self.categoryMatchCount = output.1
        }
    }

    nonisolated private static func prepareFolders(
        _ source: [FolderItem],
        query: String,
        includeHidden: Bool,
        sortField: SortField,
        ascending: Bool
    ) -> [FolderItem] {
        var result = source.filter { folder in
            (query.isEmpty || folder.parentURL != nil) &&
            (includeHidden || !folder.name.hasPrefix(".")) &&
            (query.isEmpty || folder.relativePath.localizedCaseInsensitiveContains(query))
        }
        result.sort { lhs, rhs in
            let comparison: ComparisonResult
            switch sortField {
            case .size:
                comparison = lhs.totalBytes == rhs.totalBytes
                    ? lhs.name.localizedStandardCompare(rhs.name)
                    : (lhs.totalBytes < rhs.totalBytes ? .orderedAscending : .orderedDescending)
            case .name:
                comparison = lhs.name.localizedStandardCompare(rhs.name)
            case .files:
                comparison = lhs.fileCount == rhs.fileCount
                    ? lhs.name.localizedStandardCompare(rhs.name)
                    : (lhs.fileCount < rhs.fileCount ? .orderedAscending : .orderedDescending)
            }
            return ascending ? comparison == .orderedAscending : comparison == .orderedDescending
        }
        return result
    }
}
