import Foundation

/// Health of the measured protocol source (`loomd`, the supervisor inside the workspace pod)
/// as declared in the `loomd:{…}` block of `{t:"sessions"}` frames (`server/loom/broker.mjs`).
public struct LoomdHealth: Sendable, Equatable {

    /// The five health modes emitted by the server.
    public enum Mode: String, Sendable, CaseIterable {
        /// Responded within the server's freshness window.
        case observed
        /// Previously responded, but the last good reading has aged past the threshold.
        case stale
        /// Queried on `127.0.0.1:4400` inside the pod and failed to return a usable response.
        case down
        /// Missing `@@LOOMD:` block — loomd is not running or cockpit exec omitted it.
        case absent
        /// Never queried: cockpit image predates the loomd reader.
        case unknown
    }

    public let mode: Mode
    /// `loomd`'s own clock on the last good reading (`observed_at_ms`).
    public let observedAt: Date?
    /// Cockpit sweep timestamp — the clock against which freshness is measured.
    public let readAt: Date?
    /// How many lanes the source served on its last good reading.
    public let lanes: Int
    /// Live roster of protocol lanes supervised by `loomd`.
    public let roster: [String]
    /// Named lanes that disappeared when `loomd` degraded.
    public let lost: [String]
    /// Server-reported error reason, verbatim.
    public let error: String?
    /// Client latch: whether this source has responded at least once in this session.
    public let everObserved: Bool

    public init(
        mode: Mode,
        observedAt: Date? = nil,
        readAt: Date? = nil,
        lanes: Int = 0,
        roster: [String] = [],
        lost: [String] = [],
        error: String? = nil,
        everObserved: Bool = false
    ) {
        self.mode = mode
        self.observedAt = observedAt
        self.readAt = readAt
        self.lanes = lanes
        self.roster = roster
        self.lost = lost
        self.error = error
        self.everObserved = everObserved
    }

    /// Decode the `loomd` block of a `sessions` frame. Unrecognized modes fall back to `.unknown`.
    public init(loom obj: [String: Any], everObserved: Bool = false) {
        self.mode = Mode(rawValue: (obj["mode"] as? String) ?? "") ?? .unknown
        self.observedAt = Self.date(obj["observedAt"])
        self.readAt = Self.date(obj["readAt"])
        self.lanes = (obj["lanes"] as? Int) ?? 0
        self.roster = (obj["roster"] as? [Any])?.compactMap { $0 as? String } ?? []
        self.lost = (obj["lost"] as? [Any])?.compactMap { $0 as? String } ?? []
        let serverError = (obj["error"] as? String) ?? ""
        self.error = serverError.isEmpty ? nil : serverError
        self.everObserved = everObserved
    }

    private static func date(_ any: Any?) -> Date? {
        guard let ms = any as? Double, ms > 0 else { return nil }
        return Date(timeIntervalSince1970: ms / 1000)
    }

    /// Copy with an updated list of lost lane names.
    public func naming(lost newLost: [String]) -> LoomdHealth {
        LoomdHealth(
            mode: mode, observedAt: observedAt, readAt: readAt, lanes: lanes,
            roster: roster, lost: newLost, error: error, everObserved: everObserved
        )
    }

    /// Copy with the client `everObserved` latch applied.
    public func remembering(everObserved seen: Bool) -> LoomdHealth {
        LoomdHealth(
            mode: mode, observedAt: observedAt, readAt: readAt, lanes: lanes,
            roster: roster, lost: lost, error: error, everObserved: seen
        )
    }

    // MARK: - Banner visibility

    public var isHealthy: Bool { mode == .observed }

    /// Whether `loomd` health warrants a visible degradation banner on the Fleet board.
    public var isDegraded: Bool {
        switch mode {
        case .observed:     return false
        case .down, .stale: return true
        case .absent:       return true
        case .unknown:      return everObserved || !lost.isEmpty
        }
    }

    // MARK: - Localized presentation

    public var modeLabel: String {
        switch mode {
        case .observed: return "ao vivo"
        case .stale:    return "leitura velha"
        case .down:     return "caída"
        case .absent:   return "ausente"
        case .unknown:  return "desconhecida"
        }
    }

    public var reason: String {
        if let error, !error.isEmpty { return error }
        switch mode {
        case .observed: return "o loomd respondeu neste sweep"
        case .stale:    return "a última leitura boa do loomd envelheceu"
        case .down:     return "o loomd não respondeu dentro do pod"
        case .absent:   return "o cockpit não trouxe o bloco do loomd"
        case .unknown:  return "ninguém perguntou ao loomd"
        }
    }

    public var lostSentence: String? {
        guard !lost.isEmpty else { return nil }
        let names = lost.joined(separator: " · ")
        return lost.count == 1
            ? "\(names) saiu do board junto"
            : "\(names) saíram do board junto"
    }

    public var headline: String {
        var phrase = "Fonte medida \(modeLabel). \(reason)"
        if let lostText = lostSentence { phrase += ". \(lostText)" }
        return phrase
    }
}
