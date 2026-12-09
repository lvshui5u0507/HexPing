import Foundation

enum AIClientError: LocalizedError {
    case missingAPIKey
    case invalidURL(String)
    case httpError(statusCode: Int, message: String)
    case emptyResponse
    case networkError(String)

    var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return "尚未配置 API Key（本地 Ollama 可忽略）"
        case .invalidURL(let url):
            return "接口地址无效：\(url)"
        case .httpError(let code, let message):
            return "HTTP \(code)：\(message)"
        case .emptyResponse:
            return "模型返回内容为空"
        case .networkError(let msg):
            return "网络请求失败：\(msg)"
        }
    }
}

final class AIClient: Sendable {
    private let session: URLSession

    init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 25
        cfg.timeoutIntervalForResource = 30
        self.session = URLSession(configuration: cfg)
    }

    func generateCommand(
        signalLabel: String,
        signalIntent: String,
        context: CapturedContext,
        config: AIConfig
    ) async throws -> String {
        let userText = buildUserPrompt(
            signalLabel: signalLabel,
            signalIntent: signalIntent,
            context: context
        )

        let rawReply: String
        switch config.provider {
        case .openAICompatible:
            rawReply = try await callOpenAICompatible(
                systemPrompt: config.effectiveSystemPrompt,
                userText: userText,
                jpegData: config.includeWindowScreenshot ? context.screenshotJPEGData : nil,
                config: config
            )
        case .gemini:
            rawReply = try await callGeminiNative(
                systemPrompt: config.effectiveSystemPrompt,
                userText: userText,
                jpegData: config.includeWindowScreenshot ? context.screenshotJPEGData : nil,
                config: config
            )
        }

        let cleaned = cleanModelOutput(rawReply)
        guard !cleaned.isEmpty else { throw AIClientError.emptyResponse }
        return cleaned
    }

    func testConnection(config: AIConfig) async throws -> (reply: String, elapsedMs: Int) {
        let start = CFAbsoluteTimeGetCurrent()
        let text: String
        switch config.provider {
        case .openAICompatible:
            text = try await callOpenAICompatible(
                systemPrompt: "Reply concisely.",
                userText: "请回复两个字：连接成功",
                jpegData: nil,
                config: config
            )
        case .gemini:
            text = try await callGeminiNative(
                systemPrompt: "Reply concisely.",
                userText: "请回复两个字：连接成功",
                jpegData: nil,
                config: config
            )
        }
        let elapsed = Int((CFAbsoluteTimeGetCurrent() - start) * 1000)
        return (cleanModelOutput(text), elapsed)
    }

    // MARK: - OpenAI-Compatible Endpoint

    private func callOpenAICompatible(
        systemPrompt: String,
        userText: String,
        jpegData: Data?,
        config: AIConfig
    ) async throws -> String {
        let trimmedBase = config.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let isLocal = trimmedBase.contains("localhost") || trimmedBase.contains("127.0.0.1")
        let apiKey = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if apiKey.isEmpty && !isLocal {
            throw AIClientError.missingAPIKey
        }

        let endpointString: String
        if trimmedBase.hasSuffix("/chat/completions") {
            endpointString = trimmedBase
        } else {
            endpointString = trimmedBase.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/chat/completions"
        }

        guard let url = URL(string: endpointString) else {
            throw AIClientError.invalidURL(endpointString)
        }

        let userContent: Any
        if let jpegData {
            let b64 = jpegData.base64EncodedString()
            userContent = [
                ["type": "text", "text": userText],
                [
                    "type": "image_url",
                    "image_url": [
                        "url": "data:image/jpeg;base64,\(b64)",
                        "detail": "auto"
                    ]
                ]
            ]
        } else {
            userContent = userText
        }

        let modelName = config.model.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowerModel = modelName.lowercased()
        let usesModernCompletionTokens = lowerModel.hasPrefix("gpt-6")
            || lowerModel.hasPrefix("gpt-5")
            || lowerModel.hasPrefix("o1")
            || lowerModel.hasPrefix("o3")
            || lowerModel.hasPrefix("o4")

        var payload: [String: Any] = [
            "model": modelName,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userContent]
            ]
        ]

        if usesModernCompletionTokens {
            payload["max_completion_tokens"] = 1024
        } else {
            payload["temperature"] = 0.4
            payload["max_tokens"] = 400
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await perform(request)
        guard let http = response as? HTTPURLResponse else {
            throw AIClientError.networkError("无效的 HTTP 响应")
        }

        if !(200...299).contains(http.statusCode) {
            let msg = extractErrorMessage(from: data) ?? String(data: data, encoding: .utf8) ?? "未知错误"
            throw AIClientError.httpError(statusCode: http.statusCode, message: String(msg.prefix(240)))
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let first = choices.first,
              let message = first["message"] as? [String: Any] else {
            throw AIClientError.emptyResponse
        }

        if let text = message["content"] as? String {
            return text
        }
        if let parts = message["content"] as? [[String: Any]] {
            let joined = parts.compactMap { $0["text"] as? String }.joined()
            if !joined.isEmpty { return joined }
        }
        throw AIClientError.emptyResponse
    }

    // MARK: - Google Gemini Native Endpoint

    private func callGeminiNative(
        systemPrompt: String,
        userText: String,
        jpegData: Data?,
        config: AIConfig
    ) async throws -> String {
        let apiKey = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else {
            throw AIClientError.missingAPIKey
        }

        let base = config.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let model = config.model.trimmingCharacters(in: .whitespacesAndNewlines)
        let endpointString = "\(base)/models/\(model):generateContent"

        guard var components = URLComponents(string: endpointString) else {
            throw AIClientError.invalidURL(endpointString)
        }
        components.queryItems = [URLQueryItem(name: "key", value: apiKey)]
        guard let url = components.url else {
            throw AIClientError.invalidURL(endpointString)
        }

        var parts: [[String: Any]] = [["text": userText]]
        if let jpegData {
            parts.append([
                "inline_data": [
                    "mime_type": "image/jpeg",
                    "data": jpegData.base64EncodedString()
                ]
            ])
        }

        let payload: [String: Any] = [
            "system_instruction": [
                "parts": [["text": systemPrompt]]
            ],
            "contents": [
                [
                    "role": "user",
                    "parts": parts
                ]
            ],
            "generationConfig": [
                "temperature": 0.4,
                "maxOutputTokens": 350
            ]
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await perform(request)
        guard let http = response as? HTTPURLResponse else {
            throw AIClientError.networkError("无效的 HTTP 响应")
        }

        if !(200...299).contains(http.statusCode) {
            let msg = extractErrorMessage(from: data) ?? String(data: data, encoding: .utf8) ?? "未知错误"
            throw AIClientError.httpError(statusCode: http.statusCode, message: String(msg.prefix(240)))
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = json["candidates"] as? [[String: Any]],
              let first = candidates.first,
              let content = first["content"] as? [String: Any],
              let replyParts = content["parts"] as? [[String: Any]] else {
            throw AIClientError.emptyResponse
        }

        let text = replyParts.compactMap { $0["text"] as? String }.joined()
        guard !text.isEmpty else { throw AIClientError.emptyResponse }
        return text
    }

    // MARK: - Helpers

    private func perform(_ request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await session.data(for: request)
        } catch {
            throw AIClientError.networkError(error.localizedDescription)
        }
    }

    private func buildUserPrompt(
        signalLabel: String,
        signalIntent: String,
        context: CapturedContext
    ) -> String {
        var lines: [String] = []
        lines.append("用户触发的信号标签：\(signalLabel)")
        lines.append("用户信号意图 / 解读指令：\(signalIntent)")
        lines.append("")
        lines.append("=== 当前采集到的上下文 ===")
        lines.append(context.formattedTextBlock())
        if context.screenshotJPEGData != nil {
            lines.append("\n（已附带当前前台窗口「\(context.appName)」的实时截图，请以截图里当前正在查看的对话、代码和报错为最高优先级依据来生成指令。）")
        }
        lines.append("\n请直接输出最终要填入「\(context.appName)」对话框的那一句命令：")
        return lines.joined(separator: "\n")
    }

    private func cleanModelOutput(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // Strip accidental surrounding markdown quotes or paired quotes
        if (text.hasPrefix("“") && text.hasSuffix("”")) || (text.hasPrefix("\"") && text.hasSuffix("\"")) {
            text = String(text.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return text
    }

    private func extractErrorMessage(from data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let err = json["error"] as? [String: Any], let msg = err["message"] as? String {
            return msg
        }
        if let msg = json["message"] as? String {
            return msg
        }
        return nil
    }
}
