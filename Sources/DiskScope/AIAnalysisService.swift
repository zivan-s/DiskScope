import Foundation
import Security

enum AIAnalysisError: LocalizedError {
    case invalidAPIKey
    case invalidBaseURL
    case invalidResponse
    case api(String)

    var errorDescription: String? {
        switch self {
        case .invalidAPIKey: "请先填写 API Key"
        case .invalidBaseURL: "请填写正确的 API Base URL"
        case .invalidResponse: "服务商返回了无法识别的响应"
        case let .api(message): message
        }
    }
}

enum APIKeyStore {
    private static let service = "com.local.Diskscope.llm"

    static func load(provider: LLMProvider) -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: provider.rawValue,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let value = String(data: data, encoding: .utf8) else {
            // Migrate the key stored by DiskScope 3.0.
            return provider == .openAI ? loadLegacyOpenAIKey() : ""
        }
        return value
    }

    static func save(_ value: String, provider: LLMProvider) throws {
        let key = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let lookup: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: provider.rawValue
        ]
        if key.isEmpty {
            SecItemDelete(lookup as CFDictionary)
            return
        }

        let data = Data(key.utf8)
        if SecItemCopyMatching(lookup as CFDictionary, nil) == errSecSuccess {
            let result = SecItemUpdate(lookup as CFDictionary, [kSecValueData as String: data] as CFDictionary)
            guard result == errSecSuccess else { throw AIAnalysisError.api("无法保存 API Key（\(result)）") }
        } else {
            var insert = lookup
            insert[kSecValueData as String] = data
            let result = SecItemAdd(insert as CFDictionary, nil)
            guard result == errSecSuccess else { throw AIAnalysisError.api("无法保存 API Key（\(result)）") }
        }
    }

    private static func loadLegacyOpenAIKey() -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.local.Diskscope",
            kSecAttrAccount as String: "openai-api-key",
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }
}

enum LLMAnalysisService {
    private static let instructions = "你是 macOS 磁盘整理助手。根据用户提供的本地文件或文件夹摘要，解释它可能是什么、通常有什么用途、是否可能安全清理，以及清理前应检查什么。不要声称读取了摘要中未提供的内容。用简洁中文回答，并分为：用途判断、空间观察、处理建议、风险提示。"

    static func fetchModels(
        provider: LLMProvider,
        apiKey: String,
        baseURL: String
    ) async throws -> [LLMModelOption] {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw AIAnalysisError.invalidAPIKey }
        let endpoint = try makeEndpoint(baseURL: baseURL, path: "models")
        var request = URLRequest(url: endpoint)
        request.timeoutInterval = 45
        applyAuthentication(to: &request, provider: provider, apiKey: key)

        let data = try await perform(request)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AIAnalysisError.invalidResponse
        }

        let models: [LLMModelOption]
        if provider == .gemini {
            let values = json["models"] as? [[String: Any]] ?? []
            models = values.compactMap { item in
                let methods = item["supportedGenerationMethods"] as? [String] ?? []
                guard methods.contains("generateContent"), let raw = item["name"] as? String else { return nil }
                let id = raw.replacingOccurrences(of: "models/", with: "")
                return LLMModelOption(id: id, name: item["displayName"] as? String ?? id)
            }
        } else {
            let values = json["data"] as? [[String: Any]] ?? []
            models = values.compactMap { item in
                guard let id = item["id"] as? String else { return nil }
                return LLMModelOption(id: id, name: item["display_name"] as? String ?? item["name"] as? String ?? id)
            }
        }
        guard !models.isEmpty else { throw AIAnalysisError.api("没有获取到可用模型，请检查接口地址和权限") }
        return models.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func analyze(
        provider: LLMProvider,
        apiKey: String,
        baseURL: String,
        model: String,
        context: String
    ) async throws -> String {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let modelID = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw AIAnalysisError.invalidAPIKey }
        guard !modelID.isEmpty else { throw AIAnalysisError.api("请先选择或填写模型") }

        switch provider {
        case .openAI:
            return try await analyzeWithOpenAI(key: key, baseURL: baseURL, model: modelID, context: context)
        case .anthropic:
            return try await analyzeWithAnthropic(key: key, baseURL: baseURL, model: modelID, context: context)
        case .gemini:
            return try await analyzeWithGemini(key: key, baseURL: baseURL, model: modelID, context: context)
        case .deepSeek, .openRouter, .custom:
            return try await analyzeWithChatCompletions(provider: provider, key: key, baseURL: baseURL, model: modelID, context: context)
        }
    }

    private static func analyzeWithOpenAI(key: String, baseURL: String, model: String, context: String) async throws -> String {
        var request = URLRequest(url: try makeEndpoint(baseURL: baseURL, path: "responses"))
        request.httpMethod = "POST"
        applyAuthentication(to: &request, provider: .openAI, apiKey: key)
        request.httpBody = try jsonData([
            "model": model,
            "instructions": instructions,
            "input": context,
            "max_output_tokens": 1_200
        ])
        let data = try await perform(request)
        return try outputTextFromResponses(data)
    }

    private static func analyzeWithAnthropic(key: String, baseURL: String, model: String, context: String) async throws -> String {
        var request = URLRequest(url: try makeEndpoint(baseURL: baseURL, path: "messages"))
        request.httpMethod = "POST"
        applyAuthentication(to: &request, provider: .anthropic, apiKey: key)
        request.httpBody = try jsonData([
            "model": model,
            "system": instructions,
            "max_tokens": 1_200,
            "messages": [["role": "user", "content": context]]
        ])
        let data = try await perform(request)
        let json = try object(from: data)
        let texts = (json["content"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }
        return try nonempty(texts.joined(separator: "\n"))
    }

    private static func analyzeWithGemini(key: String, baseURL: String, model: String, context: String) async throws -> String {
        let safeModel = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model
        var request = URLRequest(url: try makeEndpoint(baseURL: baseURL, path: "models/\(safeModel):generateContent"))
        request.httpMethod = "POST"
        applyAuthentication(to: &request, provider: .gemini, apiKey: key)
        request.httpBody = try jsonData([
            "systemInstruction": ["parts": [["text": instructions]]],
            "contents": [["role": "user", "parts": [["text": context]]]],
            "generationConfig": ["maxOutputTokens": 1_200]
        ])
        let data = try await perform(request)
        let json = try object(from: data)
        let candidates = json["candidates"] as? [[String: Any]] ?? []
        let texts = candidates.flatMap { candidate -> [String] in
            let content = candidate["content"] as? [String: Any]
            return (content?["parts"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }
        }
        return try nonempty(texts.joined(separator: "\n"))
    }

    private static func analyzeWithChatCompletions(provider: LLMProvider, key: String, baseURL: String, model: String, context: String) async throws -> String {
        var request = URLRequest(url: try makeEndpoint(baseURL: baseURL, path: "chat/completions"))
        request.httpMethod = "POST"
        applyAuthentication(to: &request, provider: provider, apiKey: key)
        request.httpBody = try jsonData([
            "model": model,
            "messages": [
                ["role": "system", "content": instructions],
                ["role": "user", "content": context]
            ],
            "max_tokens": 1_200,
            "stream": false
        ])
        let data = try await perform(request)
        let json = try object(from: data)
        let choices = json["choices"] as? [[String: Any]] ?? []
        let message = choices.first?["message"] as? [String: Any]
        return try nonempty(message?["content"] as? String ?? "")
    }

    static func outputTextFromResponses(_ data: Data) throws -> String {
        let json = try object(from: data)
        if let direct = json["output_text"] as? String, !direct.isEmpty { return direct }
        let output = json["output"] as? [[String: Any]] ?? []
        let texts = output.flatMap { item -> [String] in
            (item["content"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }
        }
        return try nonempty(texts.joined(separator: "\n"))
    }

    private static func applyAuthentication(to request: inout URLRequest, provider: LLMProvider, apiKey: String) {
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        switch provider {
        case .anthropic:
            request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        case .gemini:
            request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        default:
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
    }

    private static func makeEndpoint(baseURL: String, path: String) throws -> URL {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmed.isEmpty, let url = URL(string: "\(trimmed)/\(path)") else {
            throw AIAnalysisError.invalidBaseURL
        }
        return url
    }

    private static func perform(_ request: URLRequest) async throws -> Data {
        var request = request
        request.timeoutInterval = 90
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AIAnalysisError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            let json = try? object(from: data)
            let nested = (json?["error"] as? [String: Any])?["message"] as? String
            let direct = json?["message"] as? String
            throw AIAnalysisError.api(nested ?? direct ?? "API 请求失败（HTTP \(http.statusCode)）")
        }
        return data
    }

    private static func object(from data: Data) throws -> [String: Any] {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AIAnalysisError.invalidResponse
        }
        return json
    }

    private static func jsonData(_ object: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: object)
    }

    private static func nonempty(_ text: String) throws -> String {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { throw AIAnalysisError.invalidResponse }
        return value
    }
}

enum AIContextBuilder {
    private static let readableExtensions: Set<String> = [
        "txt", "md", "log", "csv", "tsv", "json", "jsonl", "xml", "yaml", "yml", "toml",
        "swift", "m", "mm", "h", "c", "cpp", "js", "ts", "tsx", "jsx", "py", "rb",
        "go", "rs", "java", "kt", "html", "css", "scss", "sql", "sh", "zsh", "plist"
    ]

    static func fileContext(_ item: FileItem) async -> String {
        await Task.detached(priority: .utility) {
            var lines = [
                "分析对象：文件",
                "名称：\(item.name)",
                "路径：\(item.relativePath)",
                "类型：\(item.category.rawValue)",
                "磁盘占用：\(ByteCountFormatter.string(fromByteCount: item.displaySize, countStyle: .file))",
                "逻辑大小：\(ByteCountFormatter.string(fromByteCount: item.logicalSize, countStyle: .file))"
            ]
            guard readableExtensions.contains(item.url.pathExtension.lowercased()) else {
                lines.append("文件内容：未发送（二进制或不支持的格式，仅根据元数据判断）")
                return lines.joined(separator: "\n")
            }
            do {
                let handle = try FileHandle(forReadingFrom: item.url)
                defer { try? handle.close() }
                let data = try handle.read(upToCount: 64 * 1_024) ?? Data()
                if let text = String(data: data, encoding: .utf8) {
                    lines.append("文件内容节选（最多 64 KB）：\n---\n\(text)\n---")
                    if item.logicalSize > Int64(data.count) { lines.append("注意：内容已截断。") }
                } else {
                    lines.append("文件内容：无法按 UTF-8 文本读取，仅根据元数据判断")
                }
            } catch {
                lines.append("文件内容：读取失败（\(error.localizedDescription)）")
            }
            return lines.joined(separator: "\n")
        }.value
    }
}
