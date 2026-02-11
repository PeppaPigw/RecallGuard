import Foundation

public enum ProviderConnectivityError: Error {
    case missingAPIKey
    case invalidResponse
    case statusCode(Int)
    case emptyResponse
}

public enum ProviderTaskCategory: String, Codable, CaseIterable, Sendable {
    case summarization
    case embeddings
    case chatAnswering
}

public enum LLMProviderKind: String, Codable, CaseIterable, Sendable {
    case none
    case ollama
    case external
}

public struct ProviderRouting: Codable, Sendable {
    public var perTaskProvider: [ProviderTaskCategory: LLMProviderKind]

    public init(perTaskProvider: [ProviderTaskCategory: LLMProviderKind] = [:]) {
        self.perTaskProvider = perTaskProvider
    }
}

public struct OpenAIConnector: Sendable {
    public var baseURL: URL

    public init(baseURL: URL = URL(string: "https://api.openai.com/v1")!) {
        self.baseURL = baseURL
    }

    public func listModels(apiKey: String) async throws -> [String] {
        guard !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ProviderConnectivityError.missingAPIKey
        }

        let endpoint = baseURL.appendingPathComponent("models")
        var request = URLRequest(url: endpoint)
        request.httpMethod = "GET"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ProviderConnectivityError.invalidResponse
        }
        guard (200 ..< 300).contains(http.statusCode) else {
            throw ProviderConnectivityError.statusCode(http.statusCode)
        }

        let decoded = try JSONDecoder().decode(OpenAIModelsResponse.self, from: data)
        let models = decoded.data.map(\.id).sorted()
        guard !models.isEmpty else {
            throw ProviderConnectivityError.emptyResponse
        }
        return models
    }

    public func createResponse(
        apiKey: String,
        model: String,
        inputText: String,
        reasoningEffort: String? = nil
    ) async throws -> String {
        guard !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ProviderConnectivityError.missingAPIKey
        }

        let endpoint = baseURL.appendingPathComponent("responses")
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        var payload: [String: Any] = [
            "model": model,
            "input": [
                [
                    "role": "user",
                    "content": inputText,
                ],
            ],
        ]
        if let reasoningEffort, !reasoningEffort.isEmpty {
            payload["reasoning"] = ["effort": reasoningEffort]
        }

        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ProviderConnectivityError.invalidResponse
        }
        guard (200 ..< 300).contains(http.statusCode) else {
            throw ProviderConnectivityError.statusCode(http.statusCode)
        }

        let text = try extractResponseText(from: data).normalizedWhitespace()
        guard !text.isEmpty else {
            throw ProviderConnectivityError.emptyResponse
        }
        return text
    }

    private func extractResponseText(from data: Data) throws -> String {
        let object = try JSONSerialization.jsonObject(with: data)
        guard let dict = object as? [String: Any] else {
            throw ProviderConnectivityError.invalidResponse
        }

        if let direct = dict["output_text"] as? String, !direct.isEmpty {
            return direct
        }

        guard let output = dict["output"] as? [[String: Any]] else {
            return ""
        }

        var pieces: [String] = []
        for item in output {
            guard let content = item["content"] as? [[String: Any]] else { continue }
            for fragment in content {
                let type = (fragment["type"] as? String) ?? ""
                if (type == "output_text" || type == "text"),
                   let text = fragment["text"] as? String,
                   !text.isEmpty
                {
                    pieces.append(text)
                }
            }
        }
        return pieces.joined(separator: "\n")
    }
}

private struct OpenAIModelsResponse: Decodable {
    var data: [OpenAIModel]
}

private struct OpenAIModel: Decodable {
    var id: String
}

public protocol EmbeddingsProvider: Sendable {
    var modelVersion: String { get }
    func embed(text: String) async throws -> [Double]
}

public struct StubEmbeddingsProvider: EmbeddingsProvider {
    public let modelVersion: String

    public init(modelVersion: String = "stub-v1") {
        self.modelVersion = modelVersion
    }

    public func embed(text: String) async throws -> [Double] {
        let tokens = text.lowercased().split(separator: " ")
        guard !tokens.isEmpty else { return Array(repeating: 0, count: 8) }

        var vector = Array(repeating: 0.0, count: 8)
        for token in tokens {
            let hash = abs(token.hashValue)
            vector[hash % 8] += 1
        }
        let norm = sqrt(vector.reduce(0) { $0 + ($1 * $1) })
        return norm == 0 ? vector : vector.map { $0 / norm }
    }
}

public protocol ExternalSendConsentProviding: Sendable {
    func isExternalSendAllowed() async -> Bool
}
