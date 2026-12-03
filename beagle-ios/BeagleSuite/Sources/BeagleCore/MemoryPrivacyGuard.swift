//
//  MemoryPrivacyGuard.swift
//  BeagleCore
//
//  Classifies captured or imported text before cluster GraphRAG++ ingestion.
//

import Foundation

public enum MemoryPrivacyGuard {
    private static let restrictedNeedles = [
        "client_secret",
        "refresh_token",
        "private key",
        "-----begin",
        "bearer ",
        "api_key",
        "password:",
        "passwd",
        "sk-",
        "xoxb-",
        "ghp_"
    ]

    public static func classify(_ texts: [String]) -> String {
        let joined = texts.joined(separator: "\n").lowercased()
        if restrictedNeedles.contains(where: { joined.contains($0) }) {
            return "restricted"
        }
        return "sensitive"
    }

    public static func isRestricted(_ texts: [String]) -> Bool {
        classify(texts) == "restricted"
    }
}
