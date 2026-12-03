//
//  LocalLLMEngine.swift
//  BeagleCore
//
//  On-device LLM inference engine backed by MLX Swift.
//  Downloads models from HuggingFace, runs inference on Neural Engine / GPU.
//
//  Tier hierarchy:
//    Tier -1:  Mamba SSM (O(1) memory, 86+ tok/s, draft/triage)
//    Tier 0:   Foundation Models (Apple, quick, sub-second)
//    Tier 0.5: MLX (on-device, deep reasoning, 8-30 tok/s)
//    Tier 1:   Local SGLang (cluster GPU)
//    Tier 2-3: Cloud (Claude, Grok)
//

import Foundation
import Observation

#if canImport(MLXLLM) && canImport(MLXLMCommon)
import MLX
import MLXLLM
import MLXLMCommon
#endif

// MARK: - Engine

@Observable
@MainActor
public final class LocalLLMEngine {

    public static let shared = LocalLLMEngine()

    static var supportsLocalRuntime: Bool {
        #if canImport(MLXLLM) && !targetEnvironment(simulator)
        return true
        #else
        return false
        #endif
    }

    #if canImport(MLXLLM)
    private static let defaultInstructions = """
    You are an exocortex — an extension of a researcher's mind working on \
    sovereign supercomputing, PBPK pharmacokinetics, heliobiology, and \
    computational neuroscience. Think deeply. Make cross-domain connections. \
    Challenge assumptions. Be intellectually provocative.
    """
    private static let defaultGenerateParameters = GenerateParameters(maxTokens: 2048, temperature: 0.7)
    #endif

    /// Physical RAM in GB, measured as floating-point. Model gating depends on this and
    /// integer division would reject a 14B model on devices that fit it.
    nonisolated public static var measuredRAMGB: Double {
        Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824.0
    }

    public internal(set) var loadState: LoadState = .idle
    public internal(set) var currentModel: OnDeviceModel? {
        didSet {
            if let model = currentModel {
                UserDefaults.standard.set(model.rawValue, forKey: "lastSelectedModel")
            }
        }
    }

    /// Last model the user selected (persisted across restarts).
    public var lastSelectedModel: OnDeviceModel? {
        guard let raw = UserDefaults.standard.string(forKey: "lastSelectedModel") else { return nil }
        return OnDeviceModel(rawValue: raw)
    }

    // MARK: - Persist across app restarts & offline environments

    /// Where local weights live. **Not** in Caches: iOS evicts Caches under storage
    /// pressure, which would wipe the model right when the user is offline inside a hospital.
    nonisolated public static var weightsBaseURL: URL {
        let fm = FileManager.default
        let root = (try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                appropriateFor: nil, create: true))
            ?? fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let dir = root.appendingPathComponent("modelos-locais", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var url = dir
        var rv = URLResourceValues()
        rv.isExcludedFromBackup = true          // weights are re-downloadable; do not back up
        try? url.setResourceValues(rv)
        return dir
    }

    /// Moves weights previously downloaded to Caches into Application Support once.
    nonisolated public static func migrateCachedWeights() {
        let fm = FileManager.default
        guard let legacyDir = fm.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("models", isDirectory: true),
              fm.fileExists(atPath: legacyDir.path) else { return }
        let targetDir = weightsBaseURL.appendingPathComponent("models", isDirectory: true)
        if fm.fileExists(atPath: targetDir.path) { return }
        try? fm.createDirectory(at: targetDir.deletingLastPathComponent(),
                                withIntermediateDirectories: true)
        try? fm.moveItem(at: legacyDir, to: targetDir)
    }

    /// Whether the weights for `model` exist on disk (`config.json` + `.safetensors`/`.npz`).
    public func hasLocalWeights(for model: OnDeviceModel) -> Bool {
        #if !canImport(MLXLLM)
        return false
        #else
        let repo = model.mlxConfiguration.name
        let dir = Self.weightsBaseURL.appendingPathComponent("models/\(repo)", isDirectory: true)
        let fm = FileManager.default
        guard fm.fileExists(atPath: dir.appendingPathComponent("config.json").path) else { return false }
        let items = (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
        return items.contains { $0.hasSuffix(".safetensors") || $0.hasSuffix(".npz") }
        #endif
    }

    /// Reloads the last selected model **only** if its weights are already present on disk.
    @discardableResult
    public func restoreLastModel() async -> Bool {
        if isReady { return true }
        if case .loading = loadState { return false }
        Self.migrateCachedWeights()
        guard let model = lastSelectedModel, hasLocalWeights(for: model) else { return false }
        await load(model)
        return isReady
    }

    public internal(set) var downloadProgress: Double = 0
    public internal(set) var isGenerating: Bool = false
    public internal(set) var tokensPerSecond: Double = 0

    public enum LoadState: Sendable, Equatable {
        case idle
        case downloading(Double)
        case loading
        case ready
        case error(String)
    }

    public var isReady: Bool { loadState == .ready }
    public var isAvailable: Bool {
        Self.supportsLocalRuntime
    }

    #if canImport(MLXLLM)
    var modelContainer: ModelContainer?
    var chatSession: ChatSession?

    // Mamba draft model (Tier -1)
    var mambaContainer: ModelContainer?
    var mambaSession: ChatSession?
    #endif

    /// Whether a Mamba draft model is loaded for speculative decoding.
    public internal(set) var mambaLoaded = false

    /// The currently loaded Mamba draft model, if any.
    public internal(set) var mambaModel: OnDeviceModel?

    /// Active system instructions in the local chat session.
    var currentInstructions: String?

    private init() {
        #if canImport(MLXLLM) && !targetEnvironment(simulator)
        // The GPU buffer cache. A 20 MB cap is right for a memory-constrained
        // iPhone, but on a Mac it throttles generation to a crawl — each token
        // thrashes the cache, so a full 2048-token turn can take many minutes and
        // read as an "eternal spinner". This bites BOTH Mac flavors: iOS-app-on-Mac
        // ("Designed for iPad") AND the native macOS build (where `isiOSAppOnMac` is
        // false). The Mac has RAM to spare; give the GPU a real cache there.
        #if os(macOS)
        Memory.cacheLimit = 512 * 1024 * 1024
        #else
        Memory.cacheLimit = ProcessInfo.processInfo.isiOSAppOnMac ? 512 * 1024 * 1024 : 20 * 1024 * 1024
        #endif
        #endif
    }

    #if canImport(MLXLLM)
    func makeChatSession(with container: ModelContainer, instructions: String? = nil) -> ChatSession {
        ChatSession(
            container,
            instructions: instructions ?? Self.defaultInstructions,
            generateParameters: Self.defaultGenerateParameters
        )
    }
    #endif

    /// Soft `/no_think` suffix for Qwen3 hybrid models to suppress lengthy `<think>` chains.
    public var noThinkingSuffix: String {
        guard let m = currentModel else { return "" }
        return m.rawValue.hasPrefix("qwen3") ? "\n\n/no_think" : ""
    }
}

// MARK: - Errors

public enum LocalLLMError: LocalizedError {
    case modelNotLoaded
    case mambaNotLoaded
    case platformNotSupported

    public var errorDescription: String? {
        switch self {
        case .modelNotLoaded: return "No model loaded. Download a model first."
        case .mambaNotLoaded: return "No Mamba draft model loaded. Load a Mamba model first."
        case .platformNotSupported: return "On-device LLM requires iOS/macOS/visionOS."
        }
    }
}
