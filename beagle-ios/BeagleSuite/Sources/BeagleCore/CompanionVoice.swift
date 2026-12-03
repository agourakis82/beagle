//
//  CompanionVoice.swift
//  BeagleCore — a boca dele, do lado do aparelho (multi-motor: OpenAI Realtime TTS 2.1 Mini pt-BR, Cluster xAI, Neural Offline)
//
//  Roteamento resiliente em 3 camadas (arquitetura de Áudio OpenAI 2026/2027):
//    1. OpenAI Realtime TTS GA (`gpt-realtime-2.1-mini` via `wss://api.openai.com/v1/realtime`,
//       substituindo `gpt-4o-mini-tts` antes do desligamento em 06/01/2027, voz padrão `marin`, PCM16 24kHz → WAV)
//    2. Cluster Beagle (`/api/mobile/v1/companion/voice`, WAV xAI quando na Tailnet/online)
//    3. On-Device Neural (`AVSpeechSynthesizer` com voz `pt-BR` Premium/Enhanced, 100% offline no hospital)
//
//  AVAudioPlayer / AVSpeechSynthesizer, nunca AVAudioEngine para leitura avulsa: tocar áudio pronto
//  ou síntese nativa não disputa o grafo de captura do microfone quando `AVAudioSession` é devolvida ao terminar.
//

import Foundation
import Observation
#if canImport(AVFoundation)
import AVFoundation
#endif

public enum CompanionVoiceEnginePreference: String, CaseIterable, Sendable, Identifiable {
    case auto = "auto"
    case openAI = "openai"
    case cluster = "cluster"
    case appleOffline = "apple-offline"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .auto: return "Automático (Realtime 2.1 → Cluster → Offline)"
        case .openAI: return "OpenAI Realtime TTS (gpt-realtime-2.1-mini · pt-BR)"
        case .cluster: return "Cluster Beagle (xAI)"
        case .appleOffline: return "100% Offline no Aparelho (Neural pt-BR)"
        }
    }
}

public enum CompanionAutoSpeakMode: String, CaseIterable, Sendable, Identifiable {
    case whenSpoken = "when-spoken"
    case always = "always"
    case manual = "manual"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .whenSpoken: return "Ao falar no microfone"
        case .always: return "Sempre falar respostas (Mãos-livres)"
        case .manual: return "Apenas manual (botão Ouvir)"
        }
    }
}

public enum CompanionVoiceActiveBackend: String, Sendable {
    case openAI = "OpenAI Realtime"
    case cluster = "Cluster"
    case neuralOffline = "Offline"
}

@Observable
@MainActor
public final class CompanionVoice: NSObject {
    nonisolated public static let enginePreferenceKey = "beagle.voice.enginePreference"
    nonisolated public static let openAIVoiceKey = "beagle.voice.openAIVoice"
    nonisolated public static let autoSpeakModeKey = "beagle.voice.autoSpeakMode"
    nonisolated public static let realtimeTTSModel = "gpt-realtime-2.1-mini"

    /// Vozes suportadas pelo endpoint GA Realtime (`gpt-realtime-2.1` / `gpt-realtime-2.1-mini`).
    nonisolated public static let supportedRealtimeVoices: Set<String> = [
        "marin", "cedar", "ash", "sage", "coral", "echo", "verse", "alloy", "ballad", "shimmer"
    ]

    /// Vozes adicionais nativas do `gpt-live-1.1` (incluindo `bossa` e `tempo` naturais em português do Brasil).
    nonisolated public static let supportedLiveVoices: Set<String> = supportedRealtimeVoices.union([
        "tempo", "bossa", "pearl", "quartz", "ripple", "halo", "vesper", "willow", "stone", "gleam", "meridian"
    ])

    public static var enginePreference: CompanionVoiceEnginePreference {
        get {
            let raw = UserDefaults.standard.string(forKey: enginePreferenceKey) ?? "auto"
            return CompanionVoiceEnginePreference(rawValue: raw) ?? .auto
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: enginePreferenceKey)
        }
    }

    public static var openAIVoice: String {
        get {
            let raw = UserDefaults.standard.string(forKey: openAIVoiceKey)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased() ?? ""
            return raw.isEmpty ? "marin" : raw
        }
        set {
            UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), forKey: openAIVoiceKey)
        }
    }

    /// Normaliza um identificador de voz para sessões `gpt-live-1.1` (suporta `marin`, `cedar`, `tempo` pt-BR, `bossa` pt-BR etc.).
    nonisolated public static func normalizedLiveVoice(_ raw: String) -> String {
        let candidate = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if candidate.isEmpty { return "marin" }
        if candidate == "onyx" { return "cedar" }
        if candidate == "nova" || candidate == "fable" { return "marin" }
        return supportedLiveVoices.contains(candidate) ? candidate : "marin"
    }

    /// Normaliza um identificador de voz para o `gpt-realtime-2.1-mini` (mapeando vozes exclusivas do Live ou legadas do `/v1/audio/speech`).
    nonisolated public static func normalizedRealtimeTTSVoice(_ raw: String) -> String {
        let candidate = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if candidate.isEmpty { return "marin" }
        switch candidate {
        case "tempo", "onyx", "stone", "meridian", "vesper":
            return "cedar"
        case "bossa", "nova", "fable", "pearl", "gleam":
            return "marin"
        default:
            return supportedRealtimeVoices.contains(candidate) ? candidate : "marin"
        }
    }

    public static var autoSpeakMode: CompanionAutoSpeakMode {
        get {
            let raw = UserDefaults.standard.string(forKey: autoSpeakModeKey) ?? CompanionAutoSpeakMode.whenSpoken.rawValue
            return CompanionAutoSpeakMode(rawValue: raw) ?? .whenSpoken
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: autoSpeakModeKey)
        }
    }

    public private(set) var isFetching: Bool = false
    public private(set) var fetchingId: String?
    public private(set) var speakingId: String?
    public private(set) var activeBackend: CompanionVoiceActiveBackend?
    public private(set) var failureReason: String?

    public var isActive: Bool { isFetching || speakingId != nil }

    private let client: BeagleClient
    private let urlSession: URLSession
    private var speechTask: Task<Void, Never>?
    private var turnGeneration: UInt64 = 0
    @ObservationIgnored private var isAudioSessionActive: Bool = false

    #if os(iOS) || os(visionOS) || os(macOS)
    private var player: AVAudioPlayer?
    private var playerContinuation: CheckedContinuation<Void, Never>?
    private let synthesizer = AVSpeechSynthesizer()
    private var synthContinuation: CheckedContinuation<Void, Never>?
    #endif

    public init(client: BeagleClient = .shared, session: URLSession = .shared) {
        self.client = client
        self.urlSession = session
        super.init()
        #if os(iOS) || os(visionOS) || os(macOS)
        self.synthesizer.delegate = self
        #endif
    }

    public func isSpeaking(_ id: String) -> Bool { speakingId == id }
    public func isFetching(_ id: String) -> Bool { isFetching && fetchingId == id }

    // MARK: - Main Control

    /// Vocalizes `text` using the configured chain (OpenAI Realtime 2.1 Mini → Cluster → Neural Offline).
    public func speak(_ text: String, id: String) async {
        let sanitized = Self.sanitizeTextForSpeech(text)
        guard !sanitized.isEmpty else { return }

        stop()
        turnGeneration &+= 1
        let gen = turnGeneration
        failureReason = nil
        isFetching = true
        fetchingId = id

        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.performSpeech(sanitizedText: sanitized, id: id, generation: gen)
        }
        speechTask = task
        await task.value
    }

    public func stop() {
        turnGeneration &+= 1
        speechTask?.cancel()
        speechTask = nil
        isFetching = false
        fetchingId = nil
        speakingId = nil
        activeBackend = nil

        #if os(iOS) || os(visionOS) || os(macOS)
        player?.stop()
        player = nil
        if let cont = playerContinuation {
            playerContinuation = nil
            cont.resume()
        }
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        if let cont = synthContinuation {
            synthContinuation = nil
            cont.resume()
        }
        #endif

        deactivateAudioSession()
    }

    // MARK: - Synthesis & Playback Pipeline

    private func performSpeech(sanitizedText: String, id: String, generation: UInt64) async {
        let pref = Self.enginePreference
        let online = NetworkMonitor.shared.isOnline
        let hasOpenAI = DirectBrainCredentials.hasOpenAI

        switch pref {
        case .appleOffline:
            isFetching = false
            fetchingId = nil
            await speakWithOfflineSynthesizer(sanitizedText, id: id, generation: generation)
            return

        case .openAI:
            if hasOpenAI && online {
                if await speakWithOpenAITTS(sanitizedText, id: id, generation: generation) { return }
            }
            guard isCurrentGeneration(generation) else { return }
            isFetching = false
            fetchingId = nil
            await speakWithOfflineSynthesizer(sanitizedText, id: id, generation: generation)
            return

        case .cluster:
            if online {
                if await speakWithCluster(sanitizedText, id: id, generation: generation) { return }
                guard isCurrentGeneration(generation) else { return }
                if hasOpenAI, await speakWithOpenAITTS(sanitizedText, id: id, generation: generation) { return }
            }
            guard isCurrentGeneration(generation) else { return }
            isFetching = false
            fetchingId = nil
            await speakWithOfflineSynthesizer(sanitizedText, id: id, generation: generation)
            return

        case .auto:
            if hasOpenAI && online {
                if await speakWithOpenAITTS(sanitizedText, id: id, generation: generation) { return }
            }
            guard isCurrentGeneration(generation) else { return }
            if online {
                if await speakWithCluster(sanitizedText, id: id, generation: generation) { return }
            }
            guard isCurrentGeneration(generation) else { return }
            isFetching = false
            fetchingId = nil
            await speakWithOfflineSynthesizer(sanitizedText, id: id, generation: generation)
        }
    }

    private func isCurrentGeneration(_ generation: UInt64) -> Bool {
        !Task.isCancelled && turnGeneration == generation
    }

    private func speakWithOpenAITTS(_ text: String, id: String, generation: UInt64) async -> Bool {
        let apiKey = DirectBrainCredentials.openAIKey
        guard !apiKey.isEmpty else { return false }
        let chunks = Self.chunkTextForSpeech(text, maxLength: 2400)
        guard !chunks.isEmpty else { return false }

        let voice = Self.openAIVoice
        var nextFetch: Task<Data?, Never>? = Task { [urlSession] in
            await Self.fetchOpenAIAudio(
                session: urlSession,
                apiKey: apiKey,
                voice: voice,
                text: chunks[0]
            )
        }

        for index in chunks.indices {
            guard isCurrentGeneration(generation) else {
                nextFetch?.cancel()
                return true
            }
            guard let currentAudio = await nextFetch?.value, !currentAudio.isEmpty else {
                nextFetch?.cancel()
                return index > 0
            }
            guard isCurrentGeneration(generation) else { return true }

            // Pre-fetch the next chunk via gpt-realtime-2.1-mini while the current chunk is playing
            if index + 1 < chunks.count {
                let nextText = chunks[index + 1]
                nextFetch = Task { [urlSession] in
                    await Self.fetchOpenAIAudio(
                        session: urlSession,
                        apiKey: apiKey,
                        voice: voice,
                        text: nextText
                    )
                }
            } else {
                nextFetch = nil
            }

            isFetching = false
            fetchingId = nil
            activeBackend = .openAI
            let played = await playAudioData(currentAudio, id: id, generation: generation)
            if !played {
                nextFetch?.cancel()
                return false
            }
        }

        if isCurrentGeneration(generation) {
            clearStateAfterCompletion()
        }
        return true
    }

    /// GA voice synthesis via `gpt-realtime-2.1-mini` (`wss://api.openai.com/v1/realtime?model=gpt-realtime-2.1-mini`),
    /// replacing the legacy `/v1/audio/speech` (`gpt-4o-mini-tts`). Returns 24 kHz mono WAV audio ready for `AVAudioPlayer`.
    nonisolated public static func fetchOpenAIAudio(
        session: URLSession,
        apiKey: String,
        voice: String,
        text: String,
        timeoutSeconds: Double = 24
    ) async -> Data? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty, !trimmed.isEmpty else { return nil }
        guard let url = URL(string: "wss://api.openai.com/v1/realtime?model=\(realtimeTTSModel)") else {
            return nil
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = timeoutSeconds
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")

        let wsTask = session.webSocketTask(with: request)
        wsTask.maximumMessageSize = 8 * 1024 * 1024
        wsTask.resume()

        let result: Data? = await withTaskGroup(of: Data?.self) { group in
            group.addTask {
                await runRealtimeTTSFlow(wsTask: wsTask, voice: voice, text: trimmed)
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(timeoutSeconds))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }

        wsTask.cancel(with: .normalClosure, reason: nil)
        return result
    }

    nonisolated private static func runRealtimeTTSFlow(
        wsTask: URLSessionWebSocketTask,
        voice: String,
        text: String
    ) async -> Data? {
        var sentSessionUpdate = false
        var sentResponseCreate = false
        var pcmBuffer = Data()

        do {
            while !Task.isCancelled {
                let message = try await wsTask.receive()
                let rawData: Data
                switch message {
                case .string(let payloadText):
                    guard let d = payloadText.data(using: .utf8) else { continue }
                    rawData = d
                case .data(let d):
                    rawData = d
                @unknown default:
                    continue
                }

                guard let json = try JSONSerialization.jsonObject(with: rawData) as? [String: Any],
                      let eventType = json["type"] as? String else {
                    continue
                }

                switch eventType {
                case "session.created":
                    guard !sentSessionUpdate else { continue }
                    sentSessionUpdate = true
                    let updatePayload = realtimeSessionUpdatePayload(voice: voice)
                    let encoded = try JSONSerialization.data(withJSONObject: updatePayload)
                    guard let str = String(data: encoded, encoding: .utf8) else { return nil }
                    try await wsTask.send(.string(str))

                case "session.updated":
                    guard !sentResponseCreate else { continue }
                    sentResponseCreate = true
                    let createPayload = realtimeSpeechResponsePayload(text: text)
                    let encoded = try JSONSerialization.data(withJSONObject: createPayload)
                    guard let str = String(data: encoded, encoding: .utf8) else { return nil }
                    try await wsTask.send(.string(str))

                case "response.output_audio.delta":
                    if let deltaBase64 = json["delta"] as? String,
                       let chunk = Data(base64Encoded: deltaBase64),
                       !chunk.isEmpty {
                        pcmBuffer.append(chunk)
                    }

                case "response.done":
                    if let responseObj = json["response"] as? [String: Any],
                       let status = responseObj["status"] as? String,
                       status != "completed",
                       pcmBuffer.isEmpty {
                        return nil
                    }
                    let wav = wrapPCM16InWAV(pcmBuffer, sampleRate: 24_000)
                    return wav.isEmpty ? nil : wav

                case "error":
                    return pcmBuffer.isEmpty ? nil : wrapPCM16InWAV(pcmBuffer, sampleRate: 24_000)

                default:
                    continue
                }
            }
        } catch {
            if !pcmBuffer.isEmpty {
                let wav = wrapPCM16InWAV(pcmBuffer, sampleRate: 24_000)
                return wav.isEmpty ? nil : wav
            }
            return nil
        }

        return nil
    }

    private func speakWithCluster(_ text: String, id: String, generation: UInt64) async -> Bool {
        let clientRef = client
        let wav: Data? = await withTaskGroup(of: Data?.self) { group in
            group.addTask {
                let res = await clientRef.companionVoice(text: text)
                return res.value
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(12))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }

        guard isCurrentGeneration(generation) else { return true }
        guard let wav, !wav.isEmpty else { return false }

        isFetching = false
        fetchingId = nil
        activeBackend = .cluster
        let ok = await playAudioData(wav, id: id, generation: generation)
        if ok && isCurrentGeneration(generation) {
            clearStateAfterCompletion()
        }
        return ok
    }

    private func playAudioData(_ data: Data, id: String, generation: UInt64) async -> Bool {
        #if os(iOS) || os(visionOS) || os(macOS)
        guard isCurrentGeneration(generation) else { return false }
        do {
            await activateAudioSession()
            guard isCurrentGeneration(generation) else {
                deactivateAudioSession()
                return false
            }
            let audioPlayer = try AVAudioPlayer(data: data)
            audioPlayer.delegate = self
            guard audioPlayer.prepareToPlay(), audioPlayer.play() else {
                deactivateAudioSession()
                return false
            }
            player = audioPlayer
            speakingId = id
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                self.playerContinuation = continuation
            }
            return true
        } catch {
            deactivateAudioSession()
            failureReason = error.localizedDescription
            return false
        }
        #else
        failureReason = "sem sessão de áudio nesta plataforma"
        return false
        #endif
    }

    private func speakWithOfflineSynthesizer(_ text: String, id: String, generation: UInt64) async {
        #if os(iOS) || os(visionOS) || os(macOS)
        guard isCurrentGeneration(generation) else { return }
        await activateAudioSession()
        guard isCurrentGeneration(generation) else {
            deactivateAudioSession()
            return
        }
        activeBackend = .neuralOffline
        speakingId = id

        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = Self.bestBrazilianPortugueseVoice()
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 1.02
        utterance.pitchMultiplier = 0.98
        utterance.postUtteranceDelay = 0.05

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            self.synthContinuation = continuation
            self.synthesizer.speak(utterance)
        }

        if isCurrentGeneration(generation) {
            clearStateAfterCompletion()
        }
        #else
        failureReason = "síntese offline indisponível nesta plataforma"
        #endif
    }

    #if os(iOS) || os(visionOS) || os(macOS)
    private static func bestBrazilianPortugueseVoice() -> AVSpeechSynthesisVoice? {
        let voices = AVSpeechSynthesisVoice.speechVoices().filter {
            $0.language.lowercased().hasPrefix("pt-br")
        }
        if let premium = voices.sorted(by: { $0.quality.rawValue > $1.quality.rawValue }).first {
            return premium
        }
        return AVSpeechSynthesisVoice(language: "pt-BR")
    }
    #endif

    private func activateAudioSession() async {
        #if os(iOS) || os(visionOS)
        isAudioSessionActive = true
        await BeagleAudioSessionCoordinator.shared.activatePlayback()
        #endif
    }

    private func deactivateAudioSession() {
        #if os(iOS) || os(visionOS)
        guard isAudioSessionActive else { return }
        isAudioSessionActive = false
        Task.detached(priority: .utility) {
            await BeagleAudioSessionCoordinator.shared.deactivate()
        }
        #endif
    }

    private func clearStateAfterCompletion() {
        isFetching = false
        fetchingId = nil
        speakingId = nil
        activeBackend = nil
        deactivateAudioSession()
    }

    fileprivate func handlePlayerFinished() {
        #if os(iOS) || os(visionOS) || os(macOS)
        player = nil
        if let cont = playerContinuation {
            playerContinuation = nil
            cont.resume()
        }
        #endif
    }

    fileprivate func handleSynthesizerFinished() {
        #if os(iOS) || os(visionOS) || os(macOS)
        if let cont = synthContinuation {
            synthContinuation = nil
            cont.resume()
        }
        #endif
    }
}

#if os(iOS) || os(visionOS) || os(macOS)
extension CompanionVoice: AVAudioPlayerDelegate, AVSpeechSynthesizerDelegate {
    nonisolated public func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            self?.handlePlayerFinished()
        }
    }

    nonisolated public func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: (any Error)?) {
        Task { @MainActor [weak self] in
            self?.handlePlayerFinished()
        }
    }

    nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            self?.handleSynthesizerFinished()
        }
    }

    nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            self?.handleSynthesizerFinished()
        }
    }
}
#endif
