import Foundation
import XCTest
@testable import RecallGuardCore

final class ExternalProviderConnectorTests: XCTestCase {
    func testOpenAIResponsesIncludesReasoningAndUsesV1Endpoint() async throws {
        let capture = RequestCapture()
        let connector = ExternalProviderConnector { request in
            await capture.set(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (Data(#"{"output_text":"OK"}"#.utf8), response)
        }

        let config = ExternalProviderConfig(
            id: "relay",
            name: "Relay",
            baseURL: "https://ai.example.com",
            modelName: "gpt-5.3-codex",
            apiStyle: .openAIResponses,
            reasoningEffort: "xhigh",
            isBuiltIn: false
        )

        let output = try await connector.complete(config: config, apiKey: "sk-test", prompt: "ping")
        XCTAssertEqual(output, "OK")

        let request = await capture.request
        XCTAssertEqual(request?.url?.absoluteString, "https://ai.example.com/v1/responses")

        let body = try XCTUnwrap(request?.httpBody)
        let object = try JSONSerialization.jsonObject(with: body) as? [String: Any]
        let reasoning = object?["reasoning"] as? [String: Any]
        XCTAssertEqual(reasoning?["effort"] as? String, "xhigh")
    }

    func testOpenAIResponsesOmitsReasoningWhenNone() async throws {
        let capture = RequestCapture()
        let connector = ExternalProviderConnector { request in
            await capture.set(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (Data(#"{"output_text":"OK"}"#.utf8), response)
        }

        let config = ExternalProviderConfig(
            id: "relay",
            name: "Relay",
            baseURL: "https://ai.example.com/v1",
            modelName: "gpt-5.3-codex",
            apiStyle: .openAIResponses,
            reasoningEffort: "none",
            isBuiltIn: false
        )

        _ = try await connector.complete(config: config, apiKey: "sk-test", prompt: "ping")

        let request = await capture.request
        XCTAssertEqual(request?.url?.absoluteString, "https://ai.example.com/v1/responses")

        let body = try XCTUnwrap(request?.httpBody)
        let object = try JSONSerialization.jsonObject(with: body) as? [String: Any]
        XCTAssertNil(object?["reasoning"])
    }

    func testOpenAIChatUsesChatCompletionsEndpoint() async throws {
        let capture = RequestCapture()
        let connector = ExternalProviderConnector { request in
            await capture.set(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (Data(#"{"choices":[{"message":{"content":"Chat OK"}}]}"#.utf8), response)
        }

        let config = ExternalProviderConfig(
            id: "chat",
            name: "Chat",
            baseURL: "https://chat.example.com/v1/",
            modelName: "model-chat",
            apiStyle: .openAIChatCompletions,
            reasoningEffort: "xhigh",
            isBuiltIn: false
        )

        let output = try await connector.complete(config: config, apiKey: "sk-test", prompt: "ping")
        XCTAssertEqual(output, "Chat OK")

        let request = await capture.request
        XCTAssertEqual(request?.url?.absoluteString, "https://chat.example.com/v1/chat/completions")
    }

    func testProviderWithoutAPIKeyDoesNotSendAuthorization() async throws {
        let capture = RequestCapture()
        let connector = ExternalProviderConnector { request in
            await capture.set(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (Data(#"{"choices":[{"message":{"content":"OK"}}]}"#.utf8), response)
        }

        let config = ExternalProviderConfig(
            id: "ollama-api",
            name: "Ollama API",
            baseURL: "https://ollama-api.example.com",
            modelName: "qwen2.5:latest",
            apiStyle: .openAIChatCompletions,
            reasoningEffort: nil,
            requiresAPIKey: false,
            isBuiltIn: true
        )

        let output = try await connector.complete(config: config, apiKey: "", prompt: "ping")
        XCTAssertEqual(output, "OK")

        let request = await capture.request
        XCTAssertEqual(request?.url?.absoluteString, "https://ollama-api.example.com/v1/chat/completions")
        XCTAssertNil(request?.value(forHTTPHeaderField: "Authorization"))
    }
}

private actor RequestCapture {
    var request: URLRequest?

    func set(_ request: URLRequest) {
        self.request = request
    }
}
