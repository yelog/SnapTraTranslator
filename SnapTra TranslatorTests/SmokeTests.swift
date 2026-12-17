import Combine
import Foundation
import XCTest
@testable import SnapTra_Translator

private extension String {
    func firstMatch(pattern: String, group: Int) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: self, range: NSRange(startIndex..., in: self)),
              let range = Range(match.range(at: group), in: self) else {
            return nil
        }
        return String(self[range])
    }
}

final class SmokeTests: XCTestCase {
    func testSmoke() {
        XCTAssertTrue(true)
    }
}

@MainActor
final class SentenceTranslationServiceStreamingTests: XCTestCase {
    override func setUp() {
        super.setUp()
        // Mocked requests must never read a real Keychain entry.
        for provider in SentenceTranslationSource.SourceType.llmProviderTypes {
            LLMProviderCredentialStore.setTestAPIKeyOverride("", for: provider)
        }
    }

    override func tearDown() {
        LLMProviderCredentialStore.clearTestAPIKeyOverrides()
        MockLLMURLProtocol.requestHandler = nil
        super.tearDown()
    }

    func testImageBlocksUseOneTextOnlyRequestAndRestoreSourceOrder() async throws {
        LLMProviderCredentialStore.setTestAPIKeyOverride("test-model-key", for: .omlx)
        let input = ["Download \"settings\"\nfor offline use", "Available space: 86 GB"]
        var requests = 0
        MockLLMURLProtocol.requestHandler = { request in
            requests += 1
            XCTAssertEqual(request.url?.absoluteString, "http://127.0.0.1:8000/v1/chat/completions")
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-model-key")
            let body = try request.jsonBody()
            XCTAssertEqual(body["model"] as? String, "Hy-MT3-1.8B")
            XCTAssertEqual(body["stream"] as? Bool, false)
            let messages = try XCTUnwrap(body["messages"] as? [[String: String]])
            XCTAssertEqual(messages.map { $0["role"] }, ["user"])
            let prompt = try XCTUnwrap(messages.first?["content"])
            XCTAssertTrue(prompt.contains("zh-Hans"))
            let json = try XCTUnwrap(prompt.components(separatedBy: "\n\n").last)
            let blocks = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]])
            XCTAssertEqual(blocks.compactMap { $0["text"] as? String }, input)
            XCTAssertEqual(blocks.compactMap { $0["id"] as? Int }, [0, 1])
            return try request.mockResponse(
                #"{"choices":[{"message":{"content":"[{\"id\":1,\"text\":\"可用空间：86 GB\"},{\"id\":0,\"text\":\" 下载设置 \"}]"}}]}"#
            )
        }

        let service = SentenceTranslationService(session: .mockLLM)
        let result = try await service.translateImageBlocks(
            input,
            service: .init(provider: .omlx, configuration: .init(
                provider: .omlx, model: "Hy-MT3-1.8B", baseURL: "http://127.0.0.1:8000/v1/"
            )),
            sourceLanguage: "en",
            targetLanguage: "zh-Hans"
        )
        XCTAssertEqual(result, ["下载设置", "可用空间：86 GB"])
        XCTAssertEqual(requests, 1)
    }

    func testImageBlocksRejectIncompleteDuplicateOrInvalidTranslationsWithoutRetry() async throws {
        let service = SentenceTranslationService(session: .mockLLM)
        let invalidResponses = [
            #"[{"text":"打开"},{"text":"关闭"}]"#,
            #"[{"id":0,"text":"打开"}]"#,
            #"[{"id":0,"text":"打开"},{"id":0,"text":"关闭"}]"#,
            #"[{"id":0,"text":"打开"},{"id":2,"text":"关闭"}]"#,
            #"[{"id":0,"text":"打开"},{"id":1,"text":" "}]"#,
        ]
        var requests = 0
        for content in invalidResponses {
            MockLLMURLProtocol.requestHandler = { request in
                requests += 1
                XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer ollama")
                let body = try JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": content]]]])
                return try request.mockResponse(String(decoding: body, as: UTF8.self))
            }
            do {
                _ = try await service.translateImageBlocks(
                    ["Open", "Close"], service: .init(provider: .ollama, configuration: .init(provider: .ollama)),
                    sourceLanguage: "en", targetLanguage: "zh-Hans"
                )
                XCTFail("An invalid mapping could put text over the wrong region")
            } catch SentenceTranslationError.invalidResponse {}
        }
        XCTAssertEqual(requests, invalidResponses.count)
    }

    func testImageBatchUsesSelectedModelAndProtocol() async throws {
        let service = SentenceTranslationService(session: .mockLLM)
        let output = #"[{"id":1,"text":"关闭"},{"id":0,"text":"打开"}]"#
        for provider in SentenceTranslationSource.SourceType.llmProviderTypes {
            LLMProviderCredentialStore.setTestAPIKeyOverride("test-key", for: provider)
            let configuration = LLMProviderConfiguration(provider: provider, model: "test-model", baseURL: "https://gateway.example/v1")
            var requests = 0
            MockLLMURLProtocol.requestHandler = { request in
                requests += 1
                XCTAssertEqual(request.url?.host, "gateway.example")
                let body = try request.jsonBody()
                let response: [String: Any]
                switch provider {
                case .anthropic:
                    XCTAssertEqual(request.url?.path, "/v1/messages")
                    XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "test-key")
                    XCTAssertEqual(body["model"] as? String, "test-model")
                    response = ["content": [["type": "text", "text": output]]]
                case .gemini:
                    XCTAssertEqual(request.url?.path, "/v1/models/test-model:generateContent")
                    XCTAssertNotNil(body["contents"])
                    response = ["candidates": [["content": ["parts": [["text": output]]]]]]
                default:
                    XCTAssertEqual(request.url?.path, "/v1/chat/completions")
                    XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-key")
                    XCTAssertEqual(body["model"] as? String, "test-model")
                    response = ["choices": [["message": ["content": output]]]]
                }
                return try request.mockResponse(String(decoding: JSONSerialization.data(withJSONObject: response), as: UTF8.self))
            }
            let translations = try await service.translateImageBlocks(
                ["Open", "Close"], service: .init(provider: provider, configuration: configuration),
                sourceLanguage: "en", targetLanguage: "zh-Hans"
            )
            XCTAssertEqual(translations, ["打开", "关闭"])
            XCTAssertEqual(requests, 1)
        }
    }

    func testPlainTextBatchUsesSameGatewayForIndividualBlocks() async throws {
        let configuration = LLMProviderConfiguration(provider: .magpie, model: "test-route")
        var requests = 0
        MockLLMURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.url?.absoluteString, configuration.baseURL + "/chat/completions")
            let body = try request.jsonBody()
            XCTAssertEqual(body["model"] as? String, configuration.model)
            let messages = try XCTUnwrap(body["messages"] as? [[String: String]])
            requests += 1
            if requests == 1 {
                return try request.mockResponse(#"{"choices":[{"message":{"content":"打开\n关闭"}}]}"#)
            }
            let open = requests == 2
            XCTAssertTrue(messages.last?["content"]?.contains(open ? "Open" : "Close") == true)
            return try request.mockResponse(open
                ? #"{"choices":[{"message":{"content":"打开"}}]}"#
                : #"{"choices":[{"message":{"content":"关闭"}}]}"#)
        }
        let translations = try await SentenceTranslationService(session: .mockLLM).translateImageBlocks(
            ["Open", "Close"], service: .init(provider: .magpie, configuration: configuration),
            sourceLanguage: "en", targetLanguage: "zh-Hans"
        )
        XCTAssertEqual(translations, ["打开", "关闭"])
        XCTAssertEqual(requests, 3)
    }

    func testWebImageBlocksCheckPermissionBetweenRequests() async throws {
        var queries: [String] = []
        MockLLMURLProtocol.requestHandler = { request in
            let url = try XCTUnwrap(request.url)
            XCTAssertEqual(url.host, "translate.google.com")
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
            let query = try XCTUnwrap(items?.first { $0.name == "q" }?.value)
            queries.append(query)
            return try request.mockResponse(#"{"sentences":[{"trans":"打开"}]}"#)
        }
        do {
            _ = try await SentenceTranslationService(session: .mockLLM).translateImageBlocks(
                ["Open", "Close"], service: .init(provider: .google, configuration: nil),
                sourceLanguage: "en", targetLanguage: "zh-Hans", canSend: { queries.isEmpty }
            )
            XCTFail("Sending should stop when the service becomes unavailable")
        } catch is CancellationError {}
        XCTAssertEqual(queries, ["Open"])
    }

    func testImageBlocksRejectMismatchedProvidersBeforeSendingText() async throws {
        MockLLMURLProtocol.requestHandler = { _ in
            XCTFail("OCR text must only go to an explicitly selected supported engine")
            throw MockLLMURLProtocol.Error.unexpectedURL
        }
        let service = SentenceTranslationService(session: .mockLLM)
        do {
            _ = try await service.translateImageBlocks(
                ["Open"], service: .init(provider: .omlx, configuration: .init(provider: .magpie, model: "test-model")),
                sourceLanguage: "en", targetLanguage: "zh-Hans"
            )
            XCTFail("Expected an invalid provider error")
        } catch SentenceTranslationError.invalidRequest {}
    }

    func testImageBlocksValidateEndpointBeforeSendingText() async throws {
        MockLLMURLProtocol.requestHandler = { _ in
            XCTFail("An invalid destination must not receive OCR text")
            throw MockLLMURLProtocol.Error.unexpectedURL
        }
        let service = SentenceTranslationService(session: .mockLLM)
        for url in [
            "file:///tmp/model", "https:///v1", "http://reader@localhost:11434/v1",
            "https://localhost/v1?debug=true", "https://localhost/v1#info",
        ] {
            let configuration = LLMProviderConfiguration(provider: .ollama, baseURL: url)
            XCTAssertFalse(configuration.isValidImageTranslationEndpoint)
            do {
                _ = try await service.translateImageBlocks(
                    ["Open"], service: .init(provider: .ollama, configuration: configuration),
                    sourceLanguage: "en", targetLanguage: "zh-Hans"
                )
                XCTFail("Expected an invalid endpoint error")
            } catch SentenceTranslationError.missingConfiguration(_, let field) {
                XCTAssertEqual(field, "Base URL")
            }
        }
    }

    func testOpenAICompatibleCatalogsUseConfiguredRoutesAndCredentials() async throws {
        let cases: [(LLMProviderConfiguration, String, String?)] = [
            (.init(provider: .openAI, model: ""), "https://api.openai.com/v1/models", "Bearer test-openai"),
            (.init(provider: .deepSeek), "https://api.deepseek.com/models", "Bearer test-deepseek"),
            (.init(provider: .zhipu), "https://open.bigmodel.cn/api/paas/v4/models", "Bearer test-zhipu"),
            (.init(provider: .zhipu, zhipuRegion: .international), "https://api.z.ai/api/paas/v4/models", "Bearer test-zhipu"),
            (.init(provider: .ollama), "http://localhost:11434/v1/models", "Bearer ollama"),
            (.init(provider: .omlx), "http://localhost:8000/v1/models", nil),
            (
                .init(provider: .openAI, baseURL: "https://proxy.example/llm/v1/chat/completions/"),
                "https://proxy.example/llm/v1/models",
                "Bearer test-openai"
            ),
        ]
        let service = SentenceTranslationService(session: .mockLLM)
        for (configuration, url, authorization) in cases {
            let provider = configuration.provider
            if provider.requiresAPIKey {
                LLMProviderCredentialStore.setTestAPIKeyOverride("test-\(provider.rawValue)", for: provider)
            }
            MockLLMURLProtocol.requestHandler = { request in
                XCTAssertEqual(request.httpMethod, "GET")
                XCTAssertEqual(request.url?.absoluteString, url)
                XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), authorization)
                return try request.mockResponse("""
                {"data":[
                    {"id":"custom/z"},{"id":" "},{"id":"custom/a","output_modalities":["text"]},
                    {"id":"custom/z"},{"id":"audio","output_modalities":["audio"]}
                ]}
                """)
            }
            let ids = try await service.modelIDs(for: configuration)
            XCTAssertEqual(ids, ["custom/z", "custom/a"], provider.displayName)
        }
    }

    func testAnthropicCatalogFollowsLastIDAndDeduplicatesAcrossPages() async throws {
        LLMProviderCredentialStore.setTestAPIKeyOverride("test-anthropic", for: .anthropic)
        var cursors: [String?] = []
        MockLLMURLProtocol.requestHandler = { request in
            let url = try XCTUnwrap(request.url)
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(url.host, "api.anthropic.com")
            XCTAssertEqual(url.path, "/v1/models")
            XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "test-anthropic")
            XCTAssertEqual(request.value(forHTTPHeaderField: "anthropic-version"), "2023-06-01")
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
            cursors.append(query?.first { $0.name == "after_id" }?.value)
            if cursors.count == 1 {
                return try request.mockResponse(#"{"data":[{"id":"claude-a"}],"has_more":true,"last_id":"claude-a"}"#)
            }
            return try request.mockResponse(#"{"data":[{"id":"claude-a"},{"id":"claude-b"}],"has_more":false,"last_id":"claude-b"}"#)
        }

        let service = SentenceTranslationService(session: .mockLLM)
        let ids = try await service.modelIDs(for: .init(provider: .anthropic))
        XCTAssertEqual(cursors, [nil, "claude-a"])
        XCTAssertEqual(ids, ["claude-a", "claude-b"])
    }

    func testGeminiCatalogFollowsPageTokenAndKeepsGenerativeModels() async throws {
        LLMProviderCredentialStore.setTestAPIKeyOverride("test-gemini", for: .gemini)
        var tokens: [String?] = []
        MockLLMURLProtocol.requestHandler = { request in
            let url = try XCTUnwrap(request.url)
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(url.host, "generativelanguage.googleapis.com")
            XCTAssertEqual(url.path, "/v1beta/models")
            XCTAssertEqual(request.value(forHTTPHeaderField: "x-goog-api-key"), "test-gemini")
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
            XCTAssertNil(query?.first { $0.name == "key" })
            tokens.append(query?.first { $0.name == "pageToken" }?.value)
            if tokens.count == 1 {
                return try request.mockResponse("""
                {"models":[
                    {"name":"models/gemini-flash","supportedGenerationMethods":["countTokens","generateContent"]},
                    {"name":"models/embedding","supportedGenerationMethods":["embedContent"]}
                ],"nextPageToken":"opaque&token="}
                """)
            }
            return try request.mockResponse(#"{"models":[{"name":"models/gemini-pro","supportedGenerationMethods":["generateContent"]}]}"#)
        }

        let service = SentenceTranslationService(session: .mockLLM)
        let ids = try await service.modelIDs(for: .init(provider: .gemini))
        XCTAssertEqual(tokens, [nil, "opaque&token="])
        XCTAssertEqual(ids, ["gemini-flash", "gemini-pro"])
    }

    func testGeminiCatalogStopsOnRepeatedCursorAtCustomEndpoint() async throws {
        LLMProviderCredentialStore.setTestAPIKeyOverride("test-gemini", for: .gemini)
        var requests = 0
        MockLLMURLProtocol.requestHandler = { request in
            requests += 1
            guard requests <= 2 else { throw MockLLMURLProtocol.Error.unexpectedURL }
            XCTAssertEqual(request.url?.path, "/proxy/v1beta/models")
            return try request.mockResponse(#"{"models":[],"nextPageToken":"repeated"}"#)
        }

        let service = SentenceTranslationService(session: .mockLLM)
        do {
            _ = try await service.modelIDs(for: .init(
                provider: .gemini,
                baseURL: "https://proxy.example/proxy/v1beta/models/old:streamGenerateContent"
            ))
            XCTFail("A repeated cursor must stop pagination")
        } catch SentenceTranslationError.invalidResponse {
            XCTAssertEqual(requests, 2)
        }
    }

    func testCatalogRejectsUnexpectedProvidersAndInvalidEndpointsWithoutSendingKeys() async throws {
        MockLLMURLProtocol.requestHandler = { _ in
            XCTFail("Invalid endpoints must not receive a catalog request")
            throw MockLLMURLProtocol.Error.unexpectedURL
        }
        let service = SentenceTranslationService(session: .mockLLM)
        do {
            _ = try await service.modelIDs(for: .init(provider: .google, baseURL: "https://proxy.example"))
            XCTFail("Expected a non-LLM service to be rejected")
        } catch SentenceTranslationError.invalidRequest {}
        for url in ["", "file:///models", "https://user@proxy.example/v1", "https://proxy.example/v1?key=value"] {
            do {
                _ = try await service.modelIDs(for: .init(provider: .omlx, baseURL: url))
                XCTFail("Expected invalid URL to be rejected")
            } catch SentenceTranslationError.missingConfiguration(_, "Base URL") {}
        }
    }

    func testCatalogRequiresCredentialsBeforeSendingRequests() async throws {
        MockLLMURLProtocol.requestHandler = { _ in
            XCTFail("A missing required API key must prevent model discovery")
            throw MockLLMURLProtocol.Error.unexpectedURL
        }
        let service = SentenceTranslationService(session: .mockLLM)
        for provider in SentenceTranslationSource.SourceType.llmProviderTypes where provider.requiresAPIKey {
            do {
                _ = try await service.modelIDs(for: .init(provider: provider))
                XCTFail("Expected \(provider.displayName) to require an API key")
            } catch SentenceTranslationError.missingConfiguration(let name, let field) {
                XCTAssertEqual(name, provider.displayName)
                XCTAssertEqual(field, "API Key")
            }
        }
    }

    func testMagpieListsUniqueChatModelsAndGroupsInGatewayOrder() async throws {
        MockLLMURLProtocol.requestHandler = { request in
            let url = try XCTUnwrap(request.url)
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(url.host, "127.0.0.1")
            XCTAssertEqual(url.port, 3425)
            XCTAssertEqual(url.path, "/v1/models")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer magpie-snaptra")
            return try request.mockResponse("""
            {"data":[
                {"id":"provider/model","display_name":"My model"},
                {"id":"provider/image","kind":"image"},
                {"id":"group/fast","kind":"chat"},
                {"id":"  "},
                {"id":"provider/model"},
                {"id":"alias"}
            ]}
            """)
        }

        let service = SentenceTranslationService(session: .mockLLM)
        let ids = try await service.modelIDs(for: .init(provider: .magpie))

        XCTAssertEqual(ids, ["provider/model", "group/fast", "alias"])
    }

    func testMagpieCatalogUsesTheSameGatewayAndKeyAsAPastedChatEndpoint() async throws {
        LLMProviderCredentialStore.setTestAPIKeyOverride("test-gateway-key", for: .magpie)
        MockLLMURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.url?.absoluteString, "https://gateway.example/team-models/models")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-gateway-key")
            XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "SnapTra")
            return try request.mockResponse(#"{"data":[]}"#)
        }
        let service = SentenceTranslationService(session: .mockLLM)
        let ids = try await service.modelIDs(
            for: .init(provider: .magpie, baseURL: "https://gateway.example/team-models/chat/completions/")
        )
        XCTAssertTrue(ids.isEmpty)
    }

    func testMagpieStreamsRoutingGroupUsingLocalAppIdentity() async throws {
        MockLLMURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url?.absoluteString, "http://127.0.0.1:3425/v1/chat/completions")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer magpie-snaptra")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "text/event-stream")
            let body = try request.jsonBody()
            XCTAssertEqual(body["model"] as? String, "group/fast")
            XCTAssertEqual(body["stream"] as? Bool, true)
            XCTAssertNil(body["think"])
            return try request.mockResponse("""
            data: {"choices":[{"delta":{"reasoning_content":"internal"}}]}

            data: {"choices":[{"delta":{"content":"你"}}]}

            data: {"choices":[{"delta":{"content":"好"}}]}

            data: [DONE]

            """, contentType: "text/event-stream")
        }

        let service = SentenceTranslationService(session: .mockLLM)
        var partials: [String] = []
        let result = try await service.translateStreaming(
            text: "Hello",
            provider: .magpie,
            sourceLanguage: "en",
            targetLanguage: "zh-Hans",
            llmConfiguration: .init(provider: .magpie, model: "group/fast"),
            onPartialResult: { partials.append($0) }
        )

        XCTAssertEqual(partials, ["你", "你好"])
        XCTAssertEqual(result, "你好")
    }

    func testMagpieNonStreamingTranslationUsesCustomGatewayAndKey() async throws {
        LLMProviderCredentialStore.setTestAPIKeyOverride("test-gateway-key", for: .magpie)
        MockLLMURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url?.absoluteString, "https://gateway.example/custom/v1/chat/completions")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-gateway-key")
            let body = try request.jsonBody()
            XCTAssertEqual(body["model"] as? String, "provider/model")
            XCTAssertEqual(body["stream"] as? Bool, false)
            XCTAssertNil(body["think"])
            return try request.mockResponse(#"{"choices":[{"message":{"content":"你好"}}]}"#)
        }

        let service = SentenceTranslationService(session: .mockLLM)
        let result = try await service.translate(
            text: "Hello",
            provider: .magpie,
            sourceLanguage: "en",
            targetLanguage: "zh-Hans",
            llmConfiguration: .init(
                provider: .magpie,
                model: "provider/model",
                baseURL: "https://gateway.example/custom/v1/"
            )
        )

        XCTAssertEqual(result, "你好")
    }

    func testMagpieRequiresExplicitModelBeforeSendingText() async throws {
        MockLLMURLProtocol.requestHandler = { _ in
            XCTFail("An unconfigured model must not trigger a request")
            throw MockLLMURLProtocol.Error.unexpectedURL
        }

        let service = SentenceTranslationService(session: .mockLLM)
        do {
            _ = try await service.translate(
                text: "Hello",
                provider: .magpie,
                sourceLanguage: "en",
                targetLanguage: "zh-Hans"
            )
            XCTFail("Expected Magpie to require a model")
        } catch SentenceTranslationError.missingConfiguration(let provider, let field) {
            XCTAssertEqual(provider, "Magpie")
            XCTAssertEqual(field, "Model")
        }
    }

    func testLatencySkipsQueuedMagpieRequestAfterGatewayChanges() async throws {
        let suiteName = "MagpieLatency.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)
        settings.sentenceTranslationSources = [
            .init(id: UUID(), type: .ollama, isEnabled: true),
            .init(id: UUID(), type: .magpie, isEnabled: true),
        ]
        settings.updateLLMProviderConfiguration(for: .magpie, model: "group/fast", baseURL: "https://old.example/v1")
        MockLLMURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.url?.host, "localhost")
            return try request.mockResponse(#"{"choices":[{"message":{"content":"你好"}}]}"#)
        }
        let tester = SentenceLatencyTester(service: SentenceTranslationService(session: .mockLLM))
        let observation = tester.$latencies.sink { results in
            if case .success = results[.ollama], results[.magpie] == .testing {
                settings.updateLLMProviderConfiguration(for: .magpie, model: "group/fast", baseURL: "https://new.example/v1")
            }
        }
        defer { observation.cancel() }
        await tester.testAll(settings: settings)
        XCTAssertEqual(tester.latencies[.magpie], .pending)
        XCTAssertEqual(settings.llmProviderConfiguration(for: .magpie).baseURL, "https://new.example/v1")
    }

    func testOpenAICompatibleStreamingDisablesThinkingAndIgnoresMetadataChunks() async throws {
        let stream = """
        data: {"choices":[{"delta":{"role":"assistant"}}]}

        data: {"choices":[{"delta":{"content":"嗨"}}]}

        data: {"choices":[{"delta":{"content":"，yangyj13!"}}]}

        data: {"choices":[{"finish_reason":"stop"}]}

        data: [DONE]

        """
        var requestBodies: [[String: Any]] = []

        MockLLMURLProtocol.requestHandler = { request in
            guard request.url?.absoluteString == "https://llm.example/v1/chat/completions" else {
                throw MockLLMURLProtocol.Error.unexpectedURL
            }
            guard request.value(forHTTPHeaderField: "Accept") == "text/event-stream" else {
                throw MockLLMURLProtocol.Error.unexpectedHeader
            }
            requestBodies.append(try request.jsonBody())

            return (
                HTTPURLResponse(
                    url: request.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "text/event-stream"]
                )!,
                Data(stream.utf8)
            )
        }

        let service = SentenceTranslationService(session: .mockLLM)
        var partialResults: [String] = []

        let translation = try await service.translateStreaming(
            text: "Hi yangyj13!",
            provider: .ollama,
            sourceLanguage: "en",
            targetLanguage: "zh-Hans",
            llmConfiguration: LLMProviderConfiguration(
                provider: .ollama,
                model: "test-model",
                baseURL: "https://llm.example/v1"
            ),
            onPartialResult: { partial in
                partialResults.append(partial)
            }
        )

        XCTAssertEqual(translation, "嗨，yangyj13!")
        XCTAssertEqual(partialResults, ["嗨", "嗨，yangyj13!"])
        XCTAssertEqual(requestBodies.count, 1)
        XCTAssertEqual(requestBodies.first?["think"] as? Bool, false)
    }

    func testOpenAICompatibleStreamingRemovesEchoedRequestDelimitersAcrossChunks() async throws {
        MockLLMURLProtocol.requestHandler = { request in
            let body = try request.jsonBody()
            let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
            let userPrompt = try XCTUnwrap(messages.last?["content"] as? String)
            let delimiterID = try XCTUnwrap(
                userPrompt.firstMatch(pattern: #"<SNAPTRA_TRANSLATION_TEXT_([0-9A-F]+)>"#, group: 1)
            )
            let differentDelimiter = "<SNAPTRA_TRANSLATION_TEXT_DEADBEEF>"
            let stream = """
            data: {"choices":[{"delta":{"content":"<SNAPTRA_TRANSL"}}]}

            data: {"choices":[{"delta":{"content":"ATION_TEXT_\(delimiterID)>\\n你好"}}]}

            data: {"choices":[{"delta":{"content":"，\(differentDelimiter)世界</SNAPTRA_TRANSLATION_"}}]}

            data: {"choices":[{"delta":{"content":"TEXT_\(delimiterID)>"}}]}

            data: [DONE]

            """

            return (
                HTTPURLResponse(
                    url: request.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "text/event-stream"]
                )!,
                Data(stream.utf8)
            )
        }

        let service = SentenceTranslationService(session: .mockLLM)
        var partialResults: [String] = []
        let translation = try await service.translateStreaming(
            text: "Hello world",
            provider: .ollama,
            sourceLanguage: "en",
            targetLanguage: "zh-Hans",
            llmConfiguration: LLMProviderConfiguration(
                provider: .ollama,
                model: "test-model",
                baseURL: "https://llm.example/v1"
            ),
            onPartialResult: { partial in
                if !partial.isEmpty, partial != partialResults.last {
                    partialResults.append(partial)
                }
            }
        )

        XCTAssertEqual(translation, "你好，<SNAPTRA_TRANSLATION_TEXT_DEADBEEF>世界")
        XCTAssertEqual(
            partialResults,
            [
                "你好",
                "你好，<SNAPTRA_TRANSLATION_TEXT_DEADBEEF>世界",
            ]
        )
    }

    func testOpenAICompatibleSyncTranslationRemovesEchoedRequestDelimiters() async throws {
        MockLLMURLProtocol.requestHandler = { request in
            guard request.url?.absoluteString == "https://llm.example/v1/chat/completions" else {
                throw MockLLMURLProtocol.Error.unexpectedURL
            }
            let body = try request.jsonBody()
            let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
            let userPrompt = try XCTUnwrap(messages.last?["content"] as? String)
            let beginDelimiter = try XCTUnwrap(
                userPrompt.firstMatch(pattern: #"<SNAPTRA_TRANSLATION_TEXT_[0-9A-F]+>"#, group: 0)
            )
            let endDelimiter = "</" + beginDelimiter.dropFirst()

            let response = """
            {
              "choices": [
                {
                  "message": {
                    "content": "\(beginDelimiter)\\n你好，世界。\\n\(endDelimiter)"
                  }
                }
              ]
            }
            """
            return (
                HTTPURLResponse(
                    url: request.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"]
                )!,
                Data(response.utf8)
            )
        }

        let service = SentenceTranslationService(session: .mockLLM)
        let translation = try await service.translate(
            text: "Hello world.",
            provider: .ollama,
            sourceLanguage: "en",
            targetLanguage: "zh-Hans",
            llmConfiguration: LLMProviderConfiguration(
                provider: .ollama,
                model: "test-model",
                baseURL: "https://llm.example/v1"
            )
        )

        XCTAssertEqual(translation, "你好，世界。")
    }

    func testLLMPromptNormalizesOCRWrappedLineBreaksSemantically() async throws {
        let stream = """
        data: {"choices":[{"delta":{"content":"如果你已经意识到自己经验不足，就不应该把时间用来练习吗？"}}]}

        data: [DONE]

        """
        var requestBody: [String: Any]?

        MockLLMURLProtocol.requestHandler = { request in
            guard request.url?.absoluteString == "https://llm.example/v1/chat/completions" else {
                throw MockLLMURLProtocol.Error.unexpectedURL
            }
            requestBody = try request.jsonBody()

            return (
                HTTPURLResponse(
                    url: request.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "text/event-stream"]
                )!,
                Data(stream.utf8)
            )
        }

        let service = SentenceTranslationService(session: .mockLLM)

        let translation = try await service.translateStreaming(
            text: """
            If you're
            aware enough
            to know you're
            inexperienced,
            then shouldn't
            you be using
            your time to
            practice?
            """,
            provider: .ollama,
            sourceLanguage: "en",
            targetLanguage: "zh-Hans",
            llmConfiguration: LLMProviderConfiguration(
                provider: .ollama,
                model: "test-model",
                baseURL: "https://llm.example/v1"
            ),
            onPartialResult: { _ in }
        )

        XCTAssertEqual(translation, "如果你已经意识到自己经验不足，就不应该把时间用来练习吗？")

        let messages = try XCTUnwrap(requestBody?["messages"] as? [[String: Any]])
        let systemPrompt = try XCTUnwrap(messages.first?["content"] as? String)
        let userPrompt = try XCTUnwrap(messages.dropFirst().first?["content"] as? String)

        XCTAssertTrue(systemPrompt.contains("Normalize OCR line breaks by meaning"))
        XCTAssertTrue(systemPrompt.contains("if a line break only splits one continuous sentence"))
        XCTAssertTrue(systemPrompt.contains("Preserve line breaks that carry structure or meaning"))
        XCTAssertTrue(systemPrompt.contains("list items"))
        XCTAssertTrue(userPrompt.contains("If you're\naware enough\nto know you're"))
    }

    func testOpenAICompatibleStreamingRetriesWithoutThinkingWhenParameterIsUnsupported() async throws {
        let stream = """
        data: {"choices":[{"delta":{"content":"嗨，yangyj13!"}}]}

        data: [DONE]

        """
        var requestBodies: [[String: Any]] = []

        MockLLMURLProtocol.requestHandler = { request in
            guard request.url?.absoluteString == "https://llm.example/v1/chat/completions" else {
                throw MockLLMURLProtocol.Error.unexpectedURL
            }
            requestBodies.append(try request.jsonBody())

            if requestBodies.count == 1 {
                let errorBody = #"{"error":{"message":"Unsupported parameter: think"}}"#
                return (
                    HTTPURLResponse(
                        url: request.url!,
                        statusCode: 400,
                        httpVersion: nil,
                        headerFields: ["Content-Type": "application/json"]
                    )!,
                    Data(errorBody.utf8)
                )
            }

            return (
                HTTPURLResponse(
                    url: request.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "text/event-stream"]
                )!,
                Data(stream.utf8)
            )
        }

        let service = SentenceTranslationService(session: .mockLLM)

        let translation = try await service.translateStreaming(
            text: "Hi yangyj13!",
            provider: .ollama,
            sourceLanguage: "en",
            targetLanguage: "zh-Hans",
            llmConfiguration: LLMProviderConfiguration(
                provider: .ollama,
                model: "test-model",
                baseURL: "https://llm.example/v1"
            ),
            onPartialResult: { _ in }
        )

        XCTAssertEqual(translation, "嗨，yangyj13!")
        XCTAssertEqual(requestBodies.count, 2)
        XCTAssertEqual(requestBodies.first?["think"] as? Bool, false)
        XCTAssertNil(requestBodies.last?["think"])
    }

    func testOpenAICompatibleStreamingUsesNoneForGPT5MiniReasoningEffort() async throws {
        configureTemporaryOpenAIAPIKey()

        let stream = """
        data: {"choices":[{"delta":{"content":"你好"}}]}

        data: [DONE]

        """
        var requestBodies: [[String: Any]] = []

        MockLLMURLProtocol.requestHandler = { request in
            guard request.url?.absoluteString == "https://llm.example/v1/chat/completions" else {
                throw MockLLMURLProtocol.Error.unexpectedURL
            }
            guard request.value(forHTTPHeaderField: "Authorization") == "Bearer test-api-key" else {
                throw MockLLMURLProtocol.Error.unexpectedHeader
            }
            requestBodies.append(try request.jsonBody())

            return (
                HTTPURLResponse(
                    url: request.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "text/event-stream"]
                )!,
                Data(stream.utf8)
            )
        }

        let service = SentenceTranslationService(session: .mockLLM)

        let translation = try await service.translateStreaming(
            text: "Hello",
            provider: .openAI,
            sourceLanguage: "en",
            targetLanguage: "zh-Hans",
            llmConfiguration: LLMProviderConfiguration(
                provider: .openAI,
                model: "gpt-5.4-mini",
                baseURL: "https://llm.example/v1"
            ),
            onPartialResult: { _ in }
        )

        XCTAssertEqual(translation, "你好")
        XCTAssertEqual(requestBodies.count, 1)
        XCTAssertEqual(requestBodies.first?["reasoning_effort"] as? String, "none")
        XCTAssertNil(requestBodies.first?["think"])
        XCTAssertNil(requestBodies.first?["thinking"])
    }

    func testOpenAICompatibleStreamingRetriesWithoutReasoningEffortWhenValueUnsupported() async throws {
        configureTemporaryOpenAIAPIKey()

        let stream = """
        data: {"choices":[{"delta":{"content":"你好"}}]}

        data: [DONE]

        """
        var requestBodies: [[String: Any]] = []

        MockLLMURLProtocol.requestHandler = { request in
            guard request.url?.absoluteString == "https://llm.example/v1/chat/completions" else {
                throw MockLLMURLProtocol.Error.unexpectedURL
            }
            requestBodies.append(try request.jsonBody())

            if requestBodies.count == 1 {
                let errorBody = """
                {"error":{"message":"Unsupported value: 'low' is not supported with this model. Supported values are: 'none', 'medium', 'high', and 'xhigh'.","type":"invalid_request_error"}}
                """
                return (
                    HTTPURLResponse(
                        url: request.url!,
                        statusCode: 400,
                        httpVersion: nil,
                        headerFields: ["Content-Type": "application/json"]
                    )!,
                    Data(errorBody.utf8)
                )
            }

            return (
                HTTPURLResponse(
                    url: request.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "text/event-stream"]
                )!,
                Data(stream.utf8)
            )
        }

        let service = SentenceTranslationService(session: .mockLLM)

        let translation = try await service.translateStreaming(
            text: "Hello",
            provider: .openAI,
            sourceLanguage: "en",
            targetLanguage: "zh-Hans",
            llmConfiguration: LLMProviderConfiguration(
                provider: .openAI,
                model: "o4-mini",
                baseURL: "https://llm.example/v1"
            ),
            onPartialResult: { _ in }
        )

        XCTAssertEqual(translation, "你好")
        XCTAssertEqual(requestBodies.count, 2)
        XCTAssertEqual(requestBodies.first?["reasoning_effort"] as? String, "low")
        XCTAssertNil(requestBodies.last?["reasoning_effort"])
    }

    func testZhipuStreamingUsesInternationalURLAndDisablesThinking() async throws {
        configureTemporaryZhipuAPIKey()

        let stream = """
        data: {"choices":[{"delta":{"content":"你好"}}]}

        data: [DONE]

        """
        var requestBody: [String: Any]?

        MockLLMURLProtocol.requestHandler = { request in
            guard request.url?.absoluteString == "https://api.z.ai/api/paas/v4/chat/completions" else {
                throw MockLLMURLProtocol.Error.unexpectedURL
            }
            guard request.value(forHTTPHeaderField: "Authorization") == "Bearer zhipu-test-key" else {
                throw MockLLMURLProtocol.Error.unexpectedHeader
            }
            requestBody = try request.jsonBody()

            return (
                HTTPURLResponse(
                    url: request.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "text/event-stream"]
                )!,
                Data(stream.utf8)
            )
        }

        let service = SentenceTranslationService(session: .mockLLM)

        let translation = try await service.translateStreaming(
            text: "Hello",
            provider: .zhipu,
            sourceLanguage: "en",
            targetLanguage: "zh-Hans",
            llmConfiguration: LLMProviderConfiguration(
                provider: .zhipu,
                zhipuRegion: .international
            ),
            onPartialResult: { _ in }
        )

        XCTAssertEqual(translation, "你好")
        XCTAssertEqual(requestBody?["model"] as? String, "glm-4.7-flash")
        XCTAssertEqual(requestBody?["stream"] as? Bool, true)
        let thinking = try XCTUnwrap(requestBody?["thinking"] as? [String: Any])
        XCTAssertEqual(thinking["type"] as? String, "disabled")
        XCTAssertNil(requestBody?["think"])
        XCTAssertNil(requestBody?["reasoning_effort"])
    }

    private func configureTemporaryOpenAIAPIKey() {
        LLMProviderCredentialStore.setTestAPIKeyOverride("test-api-key", for: .openAI)
    }

    private func configureTemporaryZhipuAPIKey() {
        LLMProviderCredentialStore.setTestAPIKeyOverride("zhipu-test-key", for: .zhipu)
    }
}

final class ImageTranslationServiceTests: XCTestCase {
    override func tearDown() {
        ImageTranslationCredentialStore.clearTestSecretOverrides()
        MockLLMURLProtocol.requestHandler = nil
        super.tearDown()
    }

    func testLocalOrMismatchedImageProvidersCannotUploadScreenshots() async throws {
        configureTemporaryBaiduSecret()
        MockLLMURLProtocol.requestHandler = { _ in
            XCTFail("A local or mismatched request must never reach the network")
            throw MockLLMURLProtocol.Error.unexpectedURL
        }
        let service = ImageTranslationService(session: .mockLLM)
        let pairs: [(ImageTranslationProvider, ImageTranslationProvider)] = [
            (.local, .local), (.baidu, .local), (.local, .baidu),
        ]
        for (provider, configuredProvider) in pairs {
            do {
                _ = try await service.translate(
                    imageData: Data([1]), provider: provider,
                    sourceLanguage: "en", targetLanguage: "zh-Hans",
                    configuration: .init(provider: configuredProvider, appID: "test-appid")
                )
                XCTFail("Expected to reject the image upload")
            } catch SentenceTranslationError.invalidRequest {}
        }
    }

    func testBaiduImageTranslationUsesStoredAccessTokenForV2Request() async throws {
        configureTemporaryBaiduSecret()

        let translatedImageBase64 = Data("translated-image".utf8).base64EncodedString()
        var requestURLs: [String] = []

        MockLLMURLProtocol.requestHandler = { request in
            requestURLs.append(request.url?.absoluteString ?? "")

            guard request.url?.absoluteString == "https://fanyi-api.baidu.com/ait/api/picture/translate" else {
                throw MockLLMURLProtocol.Error.unexpectedURL
            }
            guard request.value(forHTTPHeaderField: "Authorization") == "Bearer test-secret" else {
                throw MockLLMURLProtocol.Error.unexpectedHeader
            }

            let response = """
            {"from":"en","to":"zh","src":"Hello","dst":"你好","paste_img":"\(translatedImageBase64)","contents":[]}
            """
            return (
                HTTPURLResponse(
                    url: request.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"]
                )!,
                Data(response.utf8)
            )
        }

        let service = ImageTranslationService(session: .mockLLM)
        let result = try await service.translate(
            imageData: Data("fake-png-data".utf8),
            provider: .baidu,
            sourceLanguage: "en",
            targetLanguage: "zh-Hans",
            configuration: ImageTranslationProviderConfiguration(
                provider: .baidu,
                appID: "test-appid",
                endpoint: "https://fanyi-api.baidu.com/ait/api/picture/translate"
            )
        )

        XCTAssertEqual(result.translatedText, "你好")
        XCTAssertEqual(requestURLs, ["https://fanyi-api.baidu.com/ait/api/picture/translate"])
    }

    func testBaiduImageTranslationUsesV2JSONRequestAndReturnsTranslatedImage() async throws {
        configureTemporaryBaiduSecret()

        let imageData = Data("fake-png-data".utf8)
        let translatedImageBase64 = Data("translated-image".utf8).base64EncodedString()
        var capturedRequest: URLRequest?
        var capturedBody: [String: Any]?

        MockLLMURLProtocol.requestHandler = { request in
            guard request.url?.absoluteString == "https://fanyi-api.baidu.com/ait/api/picture/translate" else {
                throw MockLLMURLProtocol.Error.unexpectedURL
            }
            guard request.httpMethod == "POST" else {
                throw MockLLMURLProtocol.Error.unexpectedHeader
            }
            guard request.value(forHTTPHeaderField: "Content-Type") == "application/json" else {
                throw MockLLMURLProtocol.Error.unexpectedHeader
            }
            guard request.value(forHTTPHeaderField: "Authorization") == "Bearer test-secret" else {
                throw MockLLMURLProtocol.Error.unexpectedHeader
            }
            capturedRequest = request
            capturedBody = try JSONSerialization.jsonObject(with: request.rawBody()) as? [String: Any]

            let response = """
            {"from":"en","to":"zh","src":"Hello","dst":"你好","paste_img":"\(translatedImageBase64)","contents":[]}
            """
            return (
                HTTPURLResponse(
                    url: request.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"]
                )!,
                Data(response.utf8)
            )
        }

        let service = ImageTranslationService(session: .mockLLM)
        let result = try await service.translate(
            imageData: imageData,
            provider: .baidu,
            sourceLanguage: "en",
            targetLanguage: "zh-Hans",
            configuration: ImageTranslationProviderConfiguration(
                provider: .baidu,
                appID: "test-appid",
                endpoint: "https://fanyi-api.baidu.com/ait/api/picture/translate"
            )
        )

        XCTAssertEqual(result.translatedText, "你好")
        XCTAssertEqual(result.pasteImageBase64, translatedImageBase64)
        let request = try XCTUnwrap(capturedRequest)
        let queryItems = Dictionary(
            uniqueKeysWithValues: URLComponents(url: try XCTUnwrap(request.url), resolvingAgainstBaseURL: false)?
                .queryItems?
                .compactMap { item in item.value.map { (item.name, $0) } } ?? []
        )
        XCTAssertNil(queryItems["access_token"])
        XCTAssertNil(queryItems["sign"])

        let body = try XCTUnwrap(capturedBody)
        XCTAssertEqual(body["from"] as? String, "auto")
        XCTAssertEqual(body["to"] as? String, "zh")
        XCTAssertEqual(body["appid"] as? String, "test-appid")
        XCTAssertEqual(body["content"] as? String, imageData.base64EncodedString())
        XCTAssertEqual(body["paste"] as? Int, 1)
        XCTAssertEqual(body["need_intervene"] as? Int, 0)
        XCTAssertEqual(body["view_type"] as? Int, 1)
        XCTAssertEqual(body["model_type"] as? String, "nmt")
    }

    func testBaiduImageTranslationReportsNumericV2ErrorCode() async throws {
        configureTemporaryBaiduSecret()

        MockLLMURLProtocol.requestHandler = { request in
            guard request.url?.absoluteString == "https://fanyi-api.baidu.com/ait/api/picture/translate" else {
                throw MockLLMURLProtocol.Error.unexpectedURL
            }
            guard request.value(forHTTPHeaderField: "Authorization") == "Bearer test-secret" else {
                throw MockLLMURLProtocol.Error.unexpectedHeader
            }

            let response = """
            {"error_code":55002,"error_msg":"Token 校验未通过"}
            """
            return (
                HTTPURLResponse(
                    url: request.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"]
                )!,
                Data(response.utf8)
            )
        }

        let service = ImageTranslationService(session: .mockLLM)

        do {
            _ = try await service.translate(
                imageData: Data("fake-png-data".utf8),
                provider: .baidu,
                sourceLanguage: "en",
                targetLanguage: "zh-Hans",
                configuration: ImageTranslationProviderConfiguration(
                    provider: .baidu,
                    appID: "test-appid",
                    endpoint: "https://fanyi-api.baidu.com/ait/api/picture/translate"
                )
            )
            XCTFail("Expected Baidu provider rejection")
        } catch SentenceTranslationError.providerRejected(let provider, let code, let message) {
            XCTAssertEqual(provider, ImageTranslationProvider.baidu.displayName)
            XCTAssertEqual(code, 55002)
            XCTAssertTrue(message?.contains("Token 校验未通过") == true)
            XCTAssertTrue(message?.contains("V2 Access Token") == true)
            XCTAssertTrue(message?.contains("APP Secret") == true)
            XCTAssertFalse(message?.localizedCaseInsensitiveContains("legacy") == true)
        }
    }

    func testBaiduImageTranslationNormalizesDeprecatedEndpointToV2JSONRequest() async throws {
        configureTemporaryBaiduSecret()

        let imageData = Data("fake-png-data".utf8)
        let translatedImageBase64 = Data("translated-image".utf8).base64EncodedString()
        var capturedRequest: URLRequest?
        var capturedBody: [String: Any]?

        MockLLMURLProtocol.requestHandler = { request in
            guard request.url?.absoluteString == "https://fanyi-api.baidu.com/ait/api/picture/translate" else {
                throw MockLLMURLProtocol.Error.unexpectedURL
            }
            guard request.httpMethod == "POST" else {
                throw MockLLMURLProtocol.Error.unexpectedHeader
            }
            guard request.value(forHTTPHeaderField: "Content-Type") == "application/json" else {
                throw MockLLMURLProtocol.Error.unexpectedHeader
            }
            guard request.value(forHTTPHeaderField: "Authorization") == "Bearer test-secret" else {
                throw MockLLMURLProtocol.Error.unexpectedHeader
            }
            capturedRequest = request
            capturedBody = try JSONSerialization.jsonObject(with: request.rawBody()) as? [String: Any]

            let response = """
            {"from":"en","to":"zh","src":"Hello","dst":"你好","paste_img":"\(translatedImageBase64)","contents":[]}
            """
            return (
                HTTPURLResponse(
                    url: request.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"]
                )!,
                Data(response.utf8)
            )
        }

        let service = ImageTranslationService(session: .mockLLM)
        let result = try await service.translate(
            imageData: imageData,
            provider: .baidu,
            sourceLanguage: "en",
            targetLanguage: "zh-Hans",
            configuration: ImageTranslationProviderConfiguration(
                provider: .baidu,
                appID: "test-appid",
                endpoint: "https://fanyi-api.baidu.com/api/trans/sdk/picture"
            )
        )

        XCTAssertEqual(result.translatedText, "你好")
        XCTAssertEqual(result.pasteImageBase64, translatedImageBase64)
        let request = try XCTUnwrap(capturedRequest)
        let queryItems = Dictionary(
            uniqueKeysWithValues: URLComponents(url: try XCTUnwrap(request.url), resolvingAgainstBaseURL: false)?
                .queryItems?
                .compactMap { item in item.value.map { (item.name, $0) } } ?? []
        )
        XCTAssertNil(queryItems["sign"])
        XCTAssertNil(queryItems["access_token"])

        let body = try XCTUnwrap(capturedBody)
        XCTAssertEqual(body["from"] as? String, "auto")
        XCTAssertEqual(body["to"] as? String, "zh")
        XCTAssertEqual(body["appid"] as? String, "test-appid")
        XCTAssertEqual(body["content"] as? String, imageData.base64EncodedString())
    }

    func testBaiduImageTranslationRejectsDeprecatedResponseShape() async throws {
        configureTemporaryBaiduSecret()

        MockLLMURLProtocol.requestHandler = { request in
            guard request.url?.absoluteString == "https://fanyi-api.baidu.com/ait/api/picture/translate" else {
                throw MockLLMURLProtocol.Error.unexpectedURL
            }

            let response = """
            {"error_code":"0","error_msg":"success","data":{"from":"en","to":"zh","sumSrc":"Hello","sumDst":"你好","pasteImg":"deprecated","content":[]}}
            """
            return (
                HTTPURLResponse(
                    url: request.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"]
                )!,
                Data(response.utf8)
            )
        }

        let service = ImageTranslationService(session: .mockLLM)

        do {
            _ = try await service.translate(
                imageData: Data("fake-png-data".utf8),
                provider: .baidu,
                sourceLanguage: "en",
                targetLanguage: "zh-Hans",
                configuration: ImageTranslationProviderConfiguration(
                    provider: .baidu,
                    appID: "test-appid",
                    endpoint: "https://fanyi-api.baidu.com/ait/api/picture/translate"
                )
            )
            XCTFail("Expected V2 response validation to reject deprecated response shape")
        } catch SentenceTranslationError.invalidResponse {
        }
    }

    private func configureTemporaryBaiduSecret() {
        ImageTranslationCredentialStore.setTestSecretOverride("test-secret", for: .baidu)
    }
}

final class MockLLMURLProtocol: URLProtocol {
    enum Error: Swift.Error {
        case missingHandler
        case unexpectedURL
        case unexpectedHeader
        case missingBody
    }

    static var requestHandler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let requestHandler = Self.requestHandler else {
            client?.urlProtocol(self, didFailWithError: Error.missingHandler)
            return
        }

        do {
            let (response, data) = try requestHandler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

extension URLSession {
    static var mockLLM: URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockLLMURLProtocol.self]
        return URLSession(configuration: configuration)
    }
}

extension URLRequest {
    fileprivate func mockResponse(
        _ body: String,
        contentType: String = "application/json"
    ) throws -> (HTTPURLResponse, Data) {
        let response = HTTPURLResponse(
            url: try XCTUnwrap(url),
            statusCode: 200,
            httpVersion: nil,
            headerFields: ["Content-Type": contentType]
        )
        return (try XCTUnwrap(response), Data(body.utf8))
    }

    func jsonBody() throws -> [String: Any] {
        let data: Data
        if let httpBody {
            data = httpBody
        } else if let httpBodyStream {
            data = try Data(reading: httpBodyStream)
        } else {
            throw MockLLMURLProtocol.Error.missingBody
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw MockLLMURLProtocol.Error.missingBody
        }
        return json
    }

    fileprivate func rawBody() throws -> Data {
        if let httpBody {
            return httpBody
        }
        if let httpBodyStream {
            return try Data(reading: httpBodyStream)
        }
        throw MockLLMURLProtocol.Error.missingBody
    }
}

private extension Data {
    func contains(_ needle: Data) -> Bool {
        range(of: needle) != nil
    }
}

private extension Data {
    init(reading inputStream: InputStream) throws {
        self.init()

        inputStream.open()
        defer { inputStream.close() }

        let bufferSize = 4096
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer { buffer.deallocate() }

        while inputStream.hasBytesAvailable {
            let count = inputStream.read(buffer, maxLength: bufferSize)
            if count < 0 {
                throw inputStream.streamError ?? MockLLMURLProtocol.Error.missingBody
            }
            if count == 0 {
                break
            }
            append(buffer, count: count)
        }
    }
}
