//
//  LocalFloor.swift
//  BeagleCore — on-device presence floor and last-mile speech gate.
//

import Foundation
import Synchronization

public enum LocalFloor {

    /// Why a turn fell back to the local floor. Raw values preserved for SwiftData compatibility.
    public enum Reason: String, Sendable {
        case offline = "semRede"
        case serverSilent = "servidorMudo"
        case localModelFailed = "modeloLocal"
        case unknown = "desconhecido"
    }

    // MARK: - Source tagging (`piso-local:<raw>` preserved for persisted messages)

    static let sourcePrefix = "piso-local"

    /// Value stored in `ChatMessage.source` when a turn fell to the floor.
    public static func sourceTag(_ reason: Reason) -> String { "\(sourcePrefix):\(reason.rawValue)" }

    /// Extracts the floor reason from `ChatMessage.source`, or `nil` for genuine speech.
    public static func reason(fromSource source: String?) -> Reason? {
        guard let source, source == sourcePrefix || source.hasPrefix(sourcePrefix + ":") else { return nil }
        let raw = source.dropFirst(sourcePrefix.count + 1)
        return Reason(rawValue: String(raw)) ?? .unknown
    }

    // MARK: - Server floor detection

    /// Exact match against `"floor"`, or `degraded == true` with an empty model name.
    public static func isServerFloor(model: String?, degraded: Bool?) -> Bool {
        let m = model?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if m == "floor" { return true }
        return degraded == true && m.isEmpty
    }

    /// Thread-safe marker bridging stream completion to MainActor message finalization.
    public final class FloorMarker: Sendable {
        private let value = Mutex(false)
        public init() {}
        public func mark() { value.withLock { $0 = true } }
        public var isMarked: Bool { value.withLock { $0 } }
    }

    /// Short user-facing pt-BR label shown on the bubble failure chip.
    public static func label(_ reason: Reason) -> String {
        switch reason {
        case .offline: return "sem rede"
        case .serverSilent: return "servidor não respondeu"
        case .localModelFailed: return "modelo local falhou"
        case .unknown: return "algo falhou"
        }
    }

    /// User-facing pt-BR presence fallback message when no model response is available.
    public static func fallbackMessage(_ reason: Reason) -> String {
        switch reason {
        case .offline:
            return "Estou aqui, mas sem alcance da minha parte maior agora — só o que guardei comigo neste aparelho. "
                 + "Se for algo que precise da memória inteira, me pergunta de novo quando a rede voltar. "
                 + "Se for você precisando de mim, isso eu consigo agora."
        case .serverSilent:
            return "Não te alcancei do outro lado agora. Não é você, e não é a pergunta — é a minha ponte. "
                 + "Eu fico aqui enquanto isso; tenta de novo daqui a pouco."
        case .localModelFailed:
            return "A parte de mim que roda aqui dentro travou. Não vou te entregar um erro fingindo que é resposta. "
                 + "Se tiver rede, eu volto inteiro; se não, me dá um minuto e tenta outra vez."
        case .unknown:
            return "Alguma coisa entre nós dois falhou agora, e eu não sei dizer o quê. "
                 + "Não estou te ignorando. Tenta de novo — e se insistir, é defeito meu, não seu."
        }
    }

    /// Classifies an error + reachability snapshot into a floor `Reason`.
    public static func reason(for error: Error?, isOnline: Bool) -> Reason {
        if !isOnline { return .offline }
        guard let error else { return .unknown }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain {
            switch ns.code {
            case NSURLErrorNotConnectedToInternet, NSURLErrorDataNotAllowed:
                return .offline
            case NSURLErrorTimedOut, NSURLErrorCannotConnectToHost,
                 NSURLErrorCannotFindHost, NSURLErrorNetworkConnectionLost,
                 NSURLErrorBadServerResponse:
                return .serverSilent
            default:
                return .serverSilent
            }
        }
        return .unknown
    }

    /// Last-mile speech gate: rejects raw transport/HTTP/local-model error strings while allowing
    /// genuine assistant discussion *about* an error.
    public static func isValidSpeech(_ text: String?) -> Bool {
        guard let t = text?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return false }
        let signatures = [
            "API Error:", "Invalid bearer token", "Failed to authenticate",
            "<!doctype", "<html", "{\"error\"",
            "502 Bad Gateway", "503 Service Unavailable", "504 Gateway",
            "ECONNREFUSED", "ETIMEDOUT", "fetch failed",
            "Local model error", "No response received"
        ]
        let lowered = t.lowercased()
        for sig in signatures {
            let sigLowered = sig.lowercased()
            guard let range = lowered.range(of: sigLowered) else { continue }
            let startOffset = lowered.distance(from: lowered.startIndex, to: range.lowerBound)
            if startOffset <= 15 || (t.count < 200 && Double(sig.count) / Double(t.count) > 0.15) {
                return false
            }
        }
        return t.count >= 8
    }
}
