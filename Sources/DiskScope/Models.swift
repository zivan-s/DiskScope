import Foundation
import SwiftUI

enum FileCategory: String, CaseIterable, Identifiable, Sendable {
    case image = "图片"
    case video = "视频"
    case audio = "音频"
    case document = "文档"
    case archive = "压缩包"
    case application = "应用"
    case code = "代码"
    case other = "其他"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .image: "photo"
        case .video: "film"
        case .audio: "waveform"
        case .document: "doc.text"
        case .archive: "archivebox"
        case .application: "app.dashed"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .other: "doc"
        }
    }

    var color: Color {
        switch self {
        case .image: .blue
        case .video: .purple
        case .audio: .pink
        case .document: .orange
        case .archive: .brown
        case .application: .indigo
        case .code: .green
        case .other: .gray
        }
    }

    private static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "gif", "heic", "heif", "webp", "tiff", "tif", "bmp", "svg", "raw", "dng"]
    private static let videoExtensions: Set<String> = ["mov", "mp4", "m4v", "mkv", "avi", "webm", "flv", "wmv", "mpeg", "mpg"]
    private static let audioExtensions: Set<String> = ["mp3", "m4a", "aac", "wav", "flac", "aiff", "ogg", "opus"]
    private static let documentExtensions: Set<String> = ["pdf", "doc", "docx", "pages", "txt", "rtf", "md", "xls", "xlsx", "numbers", "ppt", "pptx", "key", "epub"]
    private static let archiveExtensions: Set<String> = ["zip", "rar", "7z", "tar", "gz", "bz2", "xz", "dmg", "pkg", "iso"]
    private static let applicationExtensions: Set<String> = ["app", "appex", "framework", "bundle", "plugin"]
    private static let codeExtensions: Set<String> = ["swift", "m", "mm", "h", "c", "cpp", "js", "ts", "tsx", "jsx", "py", "rb", "go", "rs", "java", "kt", "html", "css", "scss", "json", "yaml", "yml", "toml", "sql", "sh"]

    static func classify(extension fileExtension: String) -> FileCategory {
        let ext = fileExtension.lowercased()
        if imageExtensions.contains(ext) { return .image }
        if videoExtensions.contains(ext) { return .video }
        if audioExtensions.contains(ext) { return .audio }
        if documentExtensions.contains(ext) { return .document }
        if archiveExtensions.contains(ext) { return .archive }
        if applicationExtensions.contains(ext) { return .application }
        if codeExtensions.contains(ext) { return .code }
        return .other
    }
}

struct FileItem: Identifiable, Hashable, Sendable {
    let id: URL
    let url: URL
    let name: String
    let relativePath: String
    let logicalSize: Int64
    let allocatedSize: Int64
    let modifiedAt: Date?
    let category: FileCategory
    let isHidden: Bool

    var displaySize: Int64 { allocatedSize > 0 ? allocatedSize : logicalSize }
}

struct FolderItem: Identifiable, Hashable, Sendable {
    let id: URL
    let url: URL
    let parentURL: URL?
    let name: String
    let relativePath: String
    let totalBytes: Int64
    let directBytes: Int64
    let fileCount: Int
    let directFileCount: Int
    let folderCount: Int
}

struct CategorySummary: Identifiable, Sendable {
    let category: FileCategory
    let bytes: Int64
    let count: Int

    var id: FileCategory { category }
}

struct ScanResult: Sendable {
    let items: [FileItem]
    let folders: [FolderItem]
    let folderByURL: [URL: FolderItem]
    let fileByURL: [URL: FileItem]
    let foldersByParent: [URL: [FolderItem]]
    let filesByParent: [URL: [FileItem]]
    let filesByCategory: [FileCategory: [FileItem]]
    let categorySummaries: [CategorySummary]
    let totalBytes: Int64
    let logicalBytes: Int64
    let largestFileSize: Int64
    let skippedCount: Int
    let duration: TimeInterval
}

struct ScanProgress: Sendable {
    let fileCount: Int
    let bytes: Int64
    let currentName: String
}

enum SortField: String, CaseIterable, Identifiable, Sendable {
    case size = "大小"
    case name = "名称"
    case files = "文件数量"

    var id: String { rawValue }
}

enum BrowserFilter: Hashable, Sendable {
    case folders
    case allFiles
    case category(FileCategory)
}

enum LLMProvider: String, CaseIterable, Identifiable, Sendable {
    case openAI
    case anthropic
    case gemini
    case deepSeek
    case openRouter
    case custom

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .openAI: "OpenAI"
        case .anthropic: "Anthropic Claude"
        case .gemini: "Google Gemini"
        case .deepSeek: "DeepSeek"
        case .openRouter: "OpenRouter"
        case .custom: "通用 OpenAI 兼容接口"
        }
    }

    var defaultBaseURL: String {
        switch self {
        case .openAI: "https://api.openai.com/v1"
        case .anthropic: "https://api.anthropic.com/v1"
        case .gemini: "https://generativelanguage.googleapis.com/v1beta"
        case .deepSeek: "https://api.deepseek.com"
        case .openRouter: "https://openrouter.ai/api/v1"
        case .custom: ""
        }
    }

    var defaultModel: String {
        switch self {
        case .openAI: "gpt-5.6-luna"
        case .anthropic: ""
        case .gemini: ""
        case .deepSeek: ""
        case .openRouter: ""
        case .custom: ""
        }
    }
}

struct LLMModelOption: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
}
