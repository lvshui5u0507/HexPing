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
        config: AIConfig,
        escalationLevel: Int = 1,
        escalationDirective: String? = nil,
        signalIcon: String? = nil
    ) async throws -> String {
        let attachedScreenshot: Data? = config.includeWindowScreenshot ? context.screenshotJPEGData : nil
        let userText = buildUserPrompt(
            signalLabel: signalLabel,
            signalIntent: signalIntent,
            context: context,
            hasAttachedScreenshot: attachedScreenshot != nil,
            escalationLevel: escalationLevel,
            escalationDirective: escalationDirective,
            signalIcon: signalIcon
        )

        let rawReply: String
        switch config.provider {
        case .openAICompatible:
            rawReply = try await callOpenAICompatible(
                systemPrompt: config.effectiveSystemPrompt,
                userText: userText,
                jpegData: attachedScreenshot,
                config: config
            )
        case .gemini:
            rawReply = try await callGeminiNative(
                systemPrompt: config.effectiveSystemPrompt,
                userText: userText,
                jpegData: attachedScreenshot,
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

        let normalizedBase = trimmedBase.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let endpointString: String
        if normalizedBase.hasSuffix("/chat/completions") {
            endpointString = normalizedBase
        } else {
            endpointString = normalizedBase + "/chat/completions"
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
        let effectiveModel = lowerModel.split(separator: "/").last ?? Substring(lowerModel)
        let usesModernCompletionTokens = effectiveModel.hasPrefix("gpt-6")
            || effectiveModel.hasPrefix("gpt-5")
            || effectiveModel.hasPrefix("o1")
            || effectiveModel.hasPrefix("o3")
            || effectiveModel.hasPrefix("o4")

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
        context: CapturedContext,
        hasAttachedScreenshot: Bool,
        escalationLevel: Int,
        escalationDirective: String?,
        signalIcon: String?
    ) -> String {
        var lines: [String] = []
        lines.append("用户触发的信号标签：\(signalLabel)")
        lines.append("用户信号意图 / 解读指令：\(signalIntent)")
        if let icon = signalIcon?.trimmingCharacters(in: .whitespacesAndNewlines), !icon.isEmpty {
            lines.append("信号图标基础含义（意图不明确时的兜底依据）：\(EmotionTracker.baseMeaning(forIcon: icon))")
        }
        if escalationLevel > 1 {
            let levelDesc = escalationLevel >= 3
                ? "Lv.3 MAX（连续第 3 次及以上触发同一信号，情绪与紧迫度拉满）"
                : "Lv.2（连续第 2 次触发同一信号，语气明确升级）"
            lines.append("【情绪递增等级】：\(levelDesc)")
            if let directive = escalationDirective?.trimmingCharacters(in: .whitespacesAndNewlines), !directive.isEmpty {
                lines.append("【升级语气要求（必须鲜明体现）】：\(directive)")
            }
        }
        lines.append("")
        lines.append("=== 当前采集到的上下文 ===")
        lines.append(context.formattedTextBlock())
        if hasAttachedScreenshot {
            lines.append("\n（已附带当前前台窗口「\(context.appName)」的实时截图，请以截图里当前正在查看的对话、代码和报错为最高优先级依据来生成指令。）")
        }
        lines.append("\n请模仿用户的历史表达口吻，直接输出最终要填入「\(context.appName)」对话框的那一句命令（若当前上下文不足以判断具体切入点，请直接按信号图标基础含义兜底，切勿编造细节）：")
        return lines.joined(separator: "\n")
    }

    private func cleanModelOutput(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // Strip accidental surrounding paired quotes only when there are no interior quotes of the same kind,
        // so strings like `"foo" 和 "bar"` or `“甲”和“乙”` are never corrupted.
        if text.count >= 2 {
            if text.hasPrefix("\"") && text.hasSuffix("\"") {
                let inner = text.dropFirst().dropLast()
                if !inner.contains("\"") {
                    text = String(inner).trimmingCharacters(in: .whitespacesAndNewlines)
                }
            } else if text.hasPrefix("“") && text.hasSuffix("”") {
                let inner = text.dropFirst().dropLast()
                if !inner.contains("“") && !inner.contains("”") {
                    text = String(inner).trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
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
