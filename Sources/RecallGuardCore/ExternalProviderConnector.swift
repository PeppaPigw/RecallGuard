import Foundation

public enum ExternalProviderAPIStyle: String, Codable, CaseIterable, Sendable {
    case openAIResponses
    case openAIChatCompletions
    case anthropicMessages
}

public struct ExternalProviderConfig: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var baseURL: String
    public var modelName: String
    public var apiStyle: ExternalProviderAPIStyle
    public var reasoningEffort: String?
    public var requiresAPIKey: Bool
    public var isBuiltIn: Bool

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case baseURL
        case modelName
        case apiStyle
        case reasoningEffort
        case requiresAPIKey
        case isBuiltIn
    }

    public init(
        id: String,
        name: String,
        baseURL: String,
        modelName: String,
        apiStyle: ExternalProviderAPIStyle,
        reasoningEffort: String? = nil,
        requiresAPIKey: Bool = true,
        isBuiltIn: Bool
    ) {
        self.id = id
        self.name = name
        self.baseURL = baseURL
        self.modelName = modelName
        self.apiStyle = apiStyle
        self.reasoningEffort = reasoningEffort
        self.requiresAPIKey = requiresAPIKey
        self.isBuiltIn = isBuiltIn
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        baseURL = try container.decode(String.self, forKey: .baseURL)
        modelName = try container.decode(String.self, forKey: .modelName)
        apiStyle = try container.decode(ExternalProviderAPIStyle.self, forKey: .apiStyle)
        reasoningEffort = try container.decodeIfPresent(String.self, forKey: .reasoningEffort)
        requiresAPIKey = try container.decodeIfPresent(Bool.self, forKey: .requiresAPIKey) ?? true
        isBuiltIn = try container.decode(Bool.self, forKey: .isBuiltIn)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(baseURL, forKey: .baseURL)
        try container.encode(modelName, forKey: .modelName)
        try container.encode(apiStyle, forKey: .apiStyle)
        try container.encodeIfPresent(reasoningEffort, forKey: .reasoningEffort)
        try container.encode(requiresAPIKey, forKey: .requiresAPIKey)
        try container.encode(isBuiltIn, forKey: .isBuiltIn)
    }

    public static var builtInDefaults: [ExternalProviderConfig] {
        [
            ExternalProviderConfig(
                id: "claude",
                name: "Claude",
                baseURL: "https://api.anthropic.com",
                modelName: "claude-3-5-sonnet-latest",
                apiStyle: .anthropicMessages,
                reasoningEffort: nil,
                requiresAPIKey: true,
                isBuiltIn: true
            ),
            ExternalProviderConfig(
                id: "deepseek",
                name: "DeepSeek",
                baseURL: "https://api.deepseek.com",
                modelName: "deepseek-chat",
                apiStyle: .openAIChatCompletions,
                reasoningEffort: nil,
                requiresAPIKey: true,
                isBuiltIn: true
            ),
            ExternalProviderConfig(
                id: "kimi",
                name: "Kimi",
                baseURL: "https://api.moonshot.cn",
                modelName: "moonshot-v1-8k",
                apiStyle: .openAIChatCompletions,
                reasoningEffort: nil,
                requiresAPIKey: true,
                isBuiltIn: true
            ),
            ExternalProviderConfig(
                id: "qwen",
                name: "Qwen",
                baseURL: "https://dashscope.aliyuncs.com/compatible-mode",
                modelName: "qwen-plus",
                apiStyle: .openAIChatCompletions,
                reasoningEffort: nil,
                requiresAPIKey: true,
                isBuiltIn: true
            ),
            ExternalProviderConfig(
                id: "auere",
                name: "Auere",
                baseURL: "https://api.auere.com",
                modelName: "auere-chat",
                apiStyle: .openAIChatCompletions,
                reasoningEffort: nil,
                requiresAPIKey: true,
                isBuiltIn: true
            ),
            ExternalProviderConfig(
                id: "openai-compatible",
                name: "OpenAI-Compatible",
                baseURL: "https://api.openai.com",
                modelName: "gpt-5.3-codex",
                apiStyle: .openAIResponses,
                reasoningEffort: "xhigh",
                requiresAPIKey: true,
                isBuiltIn: true
            ),
            ExternalProviderConfig(
                id: "openrouter",
                name: "OpenRouter",
                baseURL: "https://openrouter.ai/api",
                modelName: "openai/gpt-5",
                apiStyle: .openAIChatCompletions,
                reasoningEffort: nil,
                requiresAPIKey: true,
                isBuiltIn: true
            ),
            ExternalProviderConfig(
                id: "together",
                name: "Together",
                baseURL: "https://api.together.xyz",
                modelName: "meta-llama/Llama-3.3-70B-Instruct-Turbo",
                apiStyle: .openAIChatCompletions,
                reasoningEffort: nil,
                requiresAPIKey: true,
                isBuiltIn: true
            ),
            ExternalProviderConfig(
                id: "fireworks",
                name: "Fireworks",
                baseURL: "https://api.fireworks.ai/inference",
                modelName: "accounts/fireworks/models/llama-v3p1-70b-instruct",
                apiStyle: .openAIChatCompletions,
                reasoningEffort: nil,
                requiresAPIKey: true,
                isBuiltIn: true
            ),
            ExternalProviderConfig(
                id: "groq",
                name: "Groq",
                baseURL: "https://api.groq.com/openai",
                modelName: "llama-3.3-70b-versatile",
                apiStyle: .openAIChatCompletions,
                reasoningEffort: nil,
                requiresAPIKey: true,
                isBuiltIn: true
            ),
            ExternalProviderConfig(
                id: "mistral",
                name: "Mistral",
                baseURL: "https://api.mistral.ai",
                modelName: "mistral-large-latest",
                apiStyle: .openAIChatCompletions,
                reasoningEffort: nil,
                requiresAPIKey: true,
                isBuiltIn: true
            ),
            ExternalProviderConfig(
                id: "zhipu",
                name: "Zhipu",
                baseURL: "https://open.bigmodel.cn/api/paas/v4",
                modelName: "glm-4-plus",
                apiStyle: .openAIChatCompletions,
                reasoningEffort: nil,
                requiresAPIKey: true,
                isBuiltIn: true
            ),
            ExternalProviderConfig(
                id: "ollama-api",
                name: "Ollama API (Third-party)",
                baseURL: "https://ollama-api.example.com",
                modelName: "qwen2.5:latest",
                apiStyle: .openAIChatCompletions,
                reasoningEffort: nil,
                requiresAPIKey: false,
                isBuiltIn: true
            ),
        ]
    }
}

public enum ExternalProviderError: Error {
    case invalidBaseURL
    case missingAPIKey
    case statusCode(Int)
    case invalidResponse
    case emptyResponse
}

public struct ExternalProviderConnector: Sendable {
    private let sendData: @Sendable (URLRequest) async throws -> (Data, URLResponse)

    public init(
        sendData: @escaping @Sendable (URLRequest) async throws -> (Data, URLResponse) = { request in
            try await URLSession.shared.data(for: request)
        }
    ) {
        self.sendData = sendData
    }

    public func ping(config: ExternalProviderConfig, apiKey: String, prompt: String = "Reply with exactly: OK") async throws -> String {
        try await complete(config: config, apiKey: apiKey, prompt: prompt)
    }

    public func complete(config: ExternalProviderConfig, apiKey: String, prompt: String) async throws -> String {
        let normalizedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if config.requiresAPIKey, normalizedKey.isEmpty {
            throw ExternalProviderError.missingAPIKey
        }

        switch config.apiStyle {
        case .openAIResponses:
            return try await pingOpenAIResponses(config: config, apiKey: normalizedKey, prompt: prompt)
        case .openAIChatCompletions:
            return try await pingOpenAIChat(config: config, apiKey: normalizedKey, prompt: prompt)
        case .anthropicMessages:
            return try await pingAnthropic(config: config, apiKey: normalizedKey, prompt: prompt)
        }
    }

    private func pingOpenAIResponses(config: ExternalProviderConfig, apiKey: String, prompt: String) async throws -> String {
        let endpoint = try endpointURL(base: config.baseURL, path: "responses", autoPrefixV1: true)

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        if config.requiresAPIKey {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        var payload: [String: Any] = [
            "model": config.modelName,
            "input": [
                [
                    "role": "user",
                    "content": prompt,
                ],
            ],
        ]
        let effort = config.reasoningEffort?.normalizedWhitespace().lowercased()
        if let effort, !effort.isEmpty, effort != "none" {
            payload["reasoning"] = ["effort": effort]
        }

        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let data = try await send(request)
        let text = try extractResponsesOutputText(data)
        guard !text.isEmpty else { throw ExternalProviderError.emptyResponse }
        return text
    }

    private func pingOpenAIChat(config: ExternalProviderConfig, apiKey: String, prompt: String) async throws -> String {
        let endpoint = try endpointURL(base: config.baseURL, path: "chat/completions", autoPrefixV1: true)

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        if config.requiresAPIKey {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let payload: [String: Any] = [
            "model": config.modelName,
            "messages": [
                ["role": "user", "content": prompt],
            ],
            "temperature": 0,
        ]

        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let data = try await send(request)
        let object = try JSONSerialization.jsonObject(with: data)
        guard
            let dict = object as? [String: Any],
            let choices = dict["choices"] as? [[String: Any]],
            let first = choices.first,
            let message = first["message"] as? [String: Any],
            let content = message["content"] as? String
        else {
            throw ExternalProviderError.invalidResponse
        }

        let text = content.normalizedWhitespace()
        guard !text.isEmpty else { throw ExternalProviderError.emptyResponse }
        return text
    }

    private func pingAnthropic(config: ExternalProviderConfig, apiKey: String, prompt: String) async throws -> String {
        let endpoint = try endpointURL(base: config.baseURL, path: "messages", autoPrefixV1: true)

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        if config.requiresAPIKey {
            request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        }
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let payload: [String: Any] = [
            "model": config.modelName,
            "max_tokens": 64,
            "messages": [
                ["role": "user", "content": prompt],
            ],
        ]

        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let data = try await send(request)
        let object = try JSONSerialization.jsonObject(with: data)
        guard
            let dict = object as? [String: Any],
            let content = dict["content"] as? [[String: Any]]
        else {
            throw ExternalProviderError.invalidResponse
        }

        let text = content
            .compactMap { item -> String? in
                let type = item["type"] as? String
                guard type == "text" else { return nil }
                return item["text"] as? String
            }
            .joined(separator: "\n")
            .normalizedWhitespace()

        guard !text.isEmpty else { throw ExternalProviderError.emptyResponse }
        return text
    }

    private func send(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await sendData(request)
        guard let http = response as? HTTPURLResponse else {
            throw ExternalProviderError.invalidResponse
        }
        guard (200 ..< 300).contains(http.statusCode) else {
            throw ExternalProviderError.statusCode(http.statusCode)
        }
        return data
    }

    private func endpointURL(base: String, path: String, autoPrefixV1: Bool) throws -> URL {
        let trimmed = base.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmed.isEmpty else { throw ExternalProviderError.invalidBaseURL }

        if autoPrefixV1 {
            if trimmed.hasSuffix("/v1") {
                guard let url = URL(string: trimmed + "/" + path) else { throw ExternalProviderError.invalidBaseURL }
                return url
            }
            guard let url = URL(string: trimmed + "/v1/" + path) else { throw ExternalProviderError.invalidBaseURL }
            return url
        }

        guard let url = URL(string: trimmed + "/" + path) else { throw ExternalProviderError.invalidBaseURL }
        return url
    }

    private func extractResponsesOutputText(_ data: Data) throws -> String {
        let object = try JSONSerialization.jsonObject(with: data)
        guard let dict = object as? [String: Any] else {
            throw ExternalProviderError.invalidResponse
        }

        if let outputText = dict["output_text"] as? String, !outputText.isEmpty {
            return outputText.normalizedWhitespace()
        }

        guard let output = dict["output"] as? [[String: Any]] else {
            return ""
        }

        var pieces: [String] = []
        for message in output {
            guard let content = message["content"] as? [[String: Any]] else { continue }
            for item in content {
                let type = item["type"] as? String
                if (type == "output_text" || type == "text"),
                   let text = item["text"] as? String,
                   !text.isEmpty
                {
                    pieces.append(text)
                }
            }
        }

        return pieces.joined(separator: "\n").normalizedWhitespace()
    }
}
