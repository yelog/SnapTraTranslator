//
//  LLMModelCatalog.swift
//  SnapTra Translator
//

import Foundation

/// Fetches a fresh catalog with one credential snapshot. Only the chosen ID is persisted.
enum LLMModelCatalog {
    static func fetch(
        _ request: URLRequest,
        provider: SentenceTranslationSource.SourceType,
        session: URLSession
    ) async throws -> [String] {
        guard let url = request.url else { throw SentenceTranslationError.invalidRequest }
        let delegate = CatalogRedirectDelegate()
        var pageRequest = request
        var seenCursors = Set<String>()
        var seenIDs = Set<String>()
        var ids: [String] = []

        while true {
            try Task.checkCancellation()
            let (data, response) = try await session.data(for: pageRequest, delegate: delegate)
            guard let http = response as? HTTPURLResponse else { throw SentenceTranslationError.invalidResponse }
            guard (200..<300).contains(http.statusCode) else {
                throw SentenceTranslationError.providerRejected(
                    provider: provider.displayName,
                    code: http.statusCode,
                    message: nil
                )
            }

            let page = try decode(data, provider: provider)
            for id in page.ids where !id.isEmpty && seenIDs.insert(id).inserted {
                ids.append(id)
            }
            guard let cursor = page.cursor, !cursor.isEmpty else { return ids }
            guard seenCursors.insert(cursor).inserted else { throw SentenceTranslationError.invalidResponse }
            let name = provider == .gemini ? "pageToken" : "after_id"
            pageRequest.url = url.appending(queryItems: [.init(name: name, value: cursor)])
        }
    }

    private static func decode(
        _ data: Data,
        provider: SentenceTranslationSource.SourceType
    ) throws -> (ids: [String], cursor: String?) {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        if provider == .gemini {
            let page = try decoder.decode(GeminiPage.self, from: data)
            let ids = page.models.compactMap { model -> String? in
                if let methods = model.supportedGenerationMethods, !methods.contains("generateContent") {
                    return nil
                }
                let name = model.name.trimmingCharacters(in: .whitespacesAndNewlines)
                return name.hasPrefix("models/") ? String(name.dropFirst("models/".count)) : name
            }
            return (ids, page.nextPageToken)
        }

        let page = try decoder.decode(ModelPage.self, from: data)
        let ids = page.data.compactMap { model -> String? in
            // Preserve custom IDs and aliases when a server supplies no capability metadata.
            if provider == .magpie, let kind = model.kind, kind != "chat" { return nil }
            if let outputs = model.outputModalities, !outputs.isEmpty, !outputs.contains("text") { return nil }
            return model.id.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if provider == .anthropic, page.hasMore == true {
            guard let cursor = page.lastId, !cursor.isEmpty else { throw SentenceTranslationError.invalidResponse }
            return (ids, cursor)
        }
        return (ids, nil)
    }

    private struct ModelPage: Decodable {
        struct Model: Decodable {
            let id: String
            let kind: String?
            let outputModalities: [String]?
        }

        let data: [Model]
        let hasMore: Bool?
        let lastId: String?
    }

    private struct GeminiPage: Decodable {
        struct Model: Decodable {
            let name: String
            let supportedGenerationMethods: [String]?
        }

        let models: [Model]
        let nextPageToken: String?
    }
}

// Never forward a provider's custom API key header to a redirect destination.
private final class CatalogRedirectDelegate: NSObject, URLSessionTaskDelegate {
    nonisolated func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
