//
//  CognitiveRecallModels.swift
//  BeagleCockpit
//
//  Models and tailnet CognitiveAPI client for CognitiveRecallView.
//

import Foundation
import BeagleCore

// MARK: - Models (match the cockpit-web JSON)

struct RecallSource: Codable, Identifiable, Sendable {
    let n: Int
    let text: String
    let date: String?
    let source: String?
    let score: Double?
    var id: Int { n }
}

struct RecallAnswer: Codable, Sendable {
    let answer: String
    let sources: [RecallSource]
    let confidence: Double?
    let model: String?
    let scope: String?
}

struct Proposal: Codable, Identifiable, Sendable {
    let title: String
    let why: String
    let effort: String
    var id: String { title }
}

struct ProposeResult: Codable, Sendable {
    let proposals: [Proposal]
    let sources: [RecallSource]
    let model: String?
    let scope: String?
}

private struct AcceptResult: Codable, Sendable { let ok: Bool? }

// MARK: - API client (tailnet, no auth — cockpit handles backend auth)

/// Typed backend error so the UI can show the real HTTP status + body (not a generic URLError).
struct CognitiveError: LocalizedError {
    let status: Int
    let body: String
    var errorDescription: String? {
        let b = body.trimmingCharacters(in: .whitespacesAndNewlines)
        return b.isEmpty ? "HTTP \(status)" : "\(status): \(b.prefix(180))"
    }
}

struct CognitiveAPI: Sendable {
    /// Preferred URL first, then the standard cockpit fallback chain (public gateway → tailnet
    /// → IP → in-cluster). Mirrors CockpitClient's resolution so Recall works off-tailnet too.
    var baseURLs: [String]

    static let fallbackChain: [String] = BeagleEndpoints.cockpitURLs.map(\.absoluteString)

    init(preferred: String) {
        var urls: [String] = []
        let p = preferred.trimmingCharacters(in: .whitespaces)
        if !p.isEmpty { urls.append(p) }
        for u in Self.fallbackChain where !urls.contains(u) { urls.append(u) }
        baseURLs = urls
    }

    func recall(query: String, scope: String) async throws -> RecallAnswer {
        try await post("/api/recall/answer", ["query": query, "scope": scope])
    }

    func propose(scope: String) async throws -> ProposeResult {
        try await post("/api/propose", ["scope": scope])
    }

    func accept(title: String, why: String, scope: String) async throws {
        let _: AcceptResult = try await post("/api/propose/accept",
                                             ["title": title, "why": why, "scope": scope])
    }

    private func post<T: Decodable & Sendable>(_ path: String, _ body: [String: String]) async throws -> T {
        var lastError: Error = URLError(.badServerResponse)
        for base in baseURLs {
            guard let url = URL(string: base + path) else { continue }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            BeagleEndpoints.applyCockpitAuth(to: &req)
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            // Synthesis can take up to ~75s; dead hosts fail fast at the connection layer.
            req.timeoutInterval = 75
            do {
                let (data, resp) = try await URLSession.shared.data(for: req)
                guard let http = resp as? HTTPURLResponse else { lastError = URLError(.badServerResponse); continue }
                if (200..<300).contains(http.statusCode) {
                    return try JSONDecoder().decode(T.self, from: data)
                }
                let text = String(data: data, encoding: .utf8) ?? ""
                let err = CognitiveError(status: http.statusCode, body: text)
                // 4xx is deterministic (e.g. 400 "query required") — don't retry other hosts.
                if (400..<500).contains(http.statusCode) { throw err }
                lastError = err // 5xx/502/503 → try the next URL
            } catch let e as CognitiveError {
                throw e
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error // network/timeout → try the next URL
            }
        }
        throw lastError
    }
}
