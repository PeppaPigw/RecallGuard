import XCTest
@testable import RecallGuardCore

final class LiveProviderIntegrationTests: XCTestCase {
    func testOpenAILiveModelsList() async throws {
        guard shouldRunLiveTests else {
            throw XCTSkip("Set RECALLGUARD_RUN_LIVE_PROVIDER_TESTS=1 to run live provider tests")
        }

        guard let key = liveOpenAIAPIKey, !key.isEmpty else {
            throw XCTSkip("OPENAI_API_KEY not set")
        }

        if let relayBase = liveOpenAIBaseURL, !relayBase.isEmpty {
            let connector = OpenAIConnector(baseURL: normalizedAPIBaseURL(from: relayBase))
            let model = liveOpenAIModel ?? "gpt-5.3-codex"
            let effort = liveOpenAIReasoningEffort ?? "high"
            let text = try await connector.createResponse(
                apiKey: key,
                model: model,
                inputText: "Reply with exactly: OK",
                reasoningEffort: effort
            )
            XCTAssertFalse(text.isEmpty)
        } else {
            let models = try await OpenAIConnector().listModels(apiKey: key)
            XCTAssertFalse(models.isEmpty)
        }
    }

    func testExternalProviderConnectorOpenAIResponses() async throws {
        guard shouldRunLiveTests else {
            throw XCTSkip("Set RECALLGUARD_RUN_LIVE_PROVIDER_TESTS=1 to run live provider tests")
        }

        guard let key = liveOpenAIAPIKey, !key.isEmpty else {
            throw XCTSkip("OPENAI_API_KEY not set")
        }

        let relayBase = liveOpenAIBaseURL ?? "https://api.openai.com"
        let model = liveOpenAIModel ?? "gpt-5.3-codex"
        let config = ExternalProviderConfig(
            id: "live-openai-compatible",
            name: "Live OpenAI-Compatible",
            baseURL: relayBase,
            modelName: model,
            apiStyle: .openAIResponses,
            isBuiltIn: false
        )

        let output = try await ExternalProviderConnector().ping(config: config, apiKey: key, prompt: "Reply with exactly: OK")
        XCTAssertFalse(output.isEmpty)
    }

    private var shouldRunLiveTests: Bool {
        environment["RECALLGUARD_RUN_LIVE_PROVIDER_TESTS"] == "1"
    }

    private var environment: [String: String] {
        ProcessInfo.processInfo.environment
    }

    private var liveOpenAIAPIKey: String? {
        environment["OPENAI_API_KEY"] ?? environment["RECALLGUARD_LIVE_OPENAI_API_KEY"]
    }

    private var liveOpenAIBaseURL: String? {
        environment["RECALLGUARD_OPENAI_BASE_URL"] ?? environment["RECALLGUARD_LIVE_OPENAI_BASE_URL"]
    }

    private var liveOpenAIModel: String? {
        environment["RECALLGUARD_OPENAI_MODEL"] ?? environment["RECALLGUARD_LIVE_OPENAI_MODEL"]
    }

    private var liveOpenAIReasoningEffort: String? {
        environment["RECALLGUARD_OPENAI_REASONING_EFFORT"] ?? environment["RECALLGUARD_LIVE_OPENAI_REASONING_EFFORT"]
    }

    private func normalizedAPIBaseURL(from raw: String) -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if trimmed.hasSuffix("/v1") || trimmed.contains("/v1") {
            return URL(string: trimmed)!
        }
        return URL(string: trimmed + "/v1")!
    }
}
