//
//  CompanionVoice+AudioFormatting.swift
//  BeagleCore
//
//  Speech text sanitization, sentence chunking, PCM16LE-to-WAV RIFF encapsulation,
//  and OpenAI Realtime GA payload builders for CompanionVoice.
//

import Foundation

extension CompanionVoice {
    // MARK: - Sanitization & Chunking for Natural Speech

    /// Strips internal reasoning blocks above `---`, fenced code blocks, and Markdown formatting
    /// so speech synthesis reads only clean conversational text.
    nonisolated public static func sanitizeTextForSpeech(_ raw: String) -> String {
        var body = raw
        if let r = body.range(of: "\n---\n") ?? body.range(of: "\n---") {
            let before = body[..<r.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            let after = body[r.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
            let looksLikeNote = ["nota", "pergunta viva", "interpretação", "próximo movimento", "abana"]
                .contains { before.range(of: $0, options: .caseInsensitive) != nil }
            if !after.isEmpty && looksLikeNote {
                body = String(after)
            }
        }

        // Replace fenced code blocks with a brief spoken notice
        body = body.replacingOccurrences(
            of: "```[\\s\\S]*?```",
            with: " Deixei o trecho de código escrito na mensagem. ",
            options: .regularExpression
        )
        // Markdown links [text](url) -> text
        body = body.replacingOccurrences(
            of: "\\[([^\\]]+)\\]\\([^\\)]+\\)",
            with: "$1",
            options: .regularExpression
        )
        // Markdown headings, bold, inline code, and dividers
        body = body.replacingOccurrences(
            of: "(?m)^\\s*#{1,6}\\s*",
            with: "",
            options: .regularExpression
        )
        body = body.replacingOccurrences(
            of: "(?m)^\\s*[-*•]\\s+",
            with: "",
            options: .regularExpression
        )
        body = body.replacingOccurrences(of: "**", with: "")
        body = body.replacingOccurrences(of: "__", with: "")
        body = body.replacingOccurrences(of: "`", with: "")
        body = body.replacingOccurrences(
            of: "\\n{3,}",
            with: "\n\n",
            options: .regularExpression
        )
        return body.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Splits long text along paragraph and sentence boundaries for low-latency speech synthesis.
    nonisolated public static func chunkTextForSpeech(_ text: String, maxLength: Int = 2400) -> [String] {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return [] }
        guard cleaned.count > maxLength else { return [cleaned] }

        var chunks: [String] = []
        var remaining = cleaned[...]

        while !remaining.isEmpty {
            if remaining.count <= maxLength {
                let finalChunk = remaining.trimmingCharacters(in: .whitespacesAndNewlines)
                if !finalChunk.isEmpty { chunks.append(finalChunk) }
                break
            }
            let windowEnd = remaining.index(remaining.startIndex, offsetBy: maxLength)
            let slice = remaining[..<windowEnd]
            let splitPoint = slice.range(of: "\n\n", options: .backwards)?.lowerBound
                ?? slice.range(of: "\n", options: .backwards)?.lowerBound
                ?? slice.range(of: ". ", options: .backwards)?.upperBound
                ?? slice.range(of: "! ", options: .backwards)?.upperBound
                ?? slice.range(of: "? ", options: .backwards)?.upperBound
                ?? slice.range(of: " ", options: .backwards)?.lowerBound
                ?? windowEnd

            let piece = remaining[..<splitPoint].trimmingCharacters(in: .whitespacesAndNewlines)
            if !piece.isEmpty {
                chunks.append(piece)
            }
            remaining = remaining[splitPoint...].drop(while: { $0.isWhitespace || $0.isNewline })
        }
        return chunks
    }

    // MARK: - PCM16LE 24kHz → RIFF/WAVE Encapsulation & GA Realtime Protocol

    /// Wraps raw PCM16 little-endian mono samples (24 kHz OpenAI Realtime/Live default) in a 44-byte RIFF/WAVE container.
    nonisolated public static func wrapPCM16InWAV(
        _ pcmData: Data,
        sampleRate: UInt32 = 24_000,
        channels: UInt16 = 1,
        bitsPerSample: UInt16 = 16
    ) -> Data {
        let bytesPerSample = Int(channels) * Int(bitsPerSample / 8)
        let alignedCount = bytesPerSample > 0 ? (pcmData.count - (pcmData.count % bytesPerSample)) : pcmData.count
        guard alignedCount > 0 else { return Data() }

        let payload = pcmData.prefix(alignedCount)
        let dataSize = UInt32(clamping: payload.count)
        let byteRate = sampleRate * UInt32(channels) * UInt32(bitsPerSample / 8)
        let blockAlign = channels * (bitsPerSample / 8)
        let riffChunkSize = 36 &+ dataSize

        var wav = Data(capacity: 44 + payload.count)
        wav.append(contentsOf: [0x52, 0x49, 0x46, 0x46]) // "RIFF"
        wav.appendLittleEndian(riffChunkSize)
        wav.append(contentsOf: [0x57, 0x41, 0x56, 0x45]) // "WAVE"
        wav.append(contentsOf: [0x66, 0x6D, 0x74, 0x20]) // "fmt "
        wav.appendLittleEndian(UInt32(16))               // Subchunk1Size (PCM)
        wav.appendLittleEndian(UInt16(1))                // AudioFormat = 1 (PCM)
        wav.appendLittleEndian(channels)
        wav.appendLittleEndian(sampleRate)
        wav.appendLittleEndian(byteRate)
        wav.appendLittleEndian(blockAlign)
        wav.appendLittleEndian(bitsPerSample)
        wav.append(contentsOf: [0x64, 0x61, 0x74, 0x61]) // "data"
        wav.appendLittleEndian(dataSize)
        wav.append(payload)
        return wav
    }

    /// Builds the GA `session.update` event for `gpt-realtime-2.1-mini` (`output_modalities: ["audio"]`).
    nonisolated public static func realtimeSessionUpdatePayload(voice: String, eventId: String = "beagle_tts_cfg") -> [String: Any] {
        let resolvedVoice = normalizedRealtimeTTSVoice(voice)
        return [
            "type": "session.update",
            "event_id": eventId,
            "session": [
                "type": "realtime",
                "output_modalities": ["audio"],
                "audio": [
                    "output": [
                        "format": [
                            "type": "audio/pcm",
                            "rate": 24_000
                        ],
                        "voice": resolvedVoice
                    ]
                ]
            ]
        ]
    }

    /// Builds the out-of-band `response.create` (`conversation: "none"`) event for verbatim `pt-BR` speech synthesis.
    nonisolated public static func realtimeSpeechResponsePayload(text: String, eventId: String = "beagle_tts_speak") -> [String: Any] {
        [
            "type": "response.create",
            "event_id": eventId,
            "response": [
                "conversation": "none",
                "output_modalities": ["audio"],
                "instructions": """
                Você é o motor de leitura vocal em português do Brasil do Beagle.
                Leia EXATAMENTE e na íntegra o texto da mensagem do usuário, palavra por palavra, sem acrescentar saudações, introduções, comentários nem omissões.
                Fale em português do Brasil natural, caloroso, íntimo e sereno, como um grande amigo médico e cientista conversando de perto, com pausas naturais e sem tom artificial de locutor.
                """,
                "input": [
                    [
                        "type": "message",
                        "role": "user",
                        "content": [
                            [
                                "type": "input_text",
                                "text": text
                            ]
                        ]
                    ]
                ]
            ]
        ]
    }

}

private extension Data {
    mutating func appendLittleEndian(_ value: UInt16) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }

    mutating func appendLittleEndian(_ value: UInt32) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }
}
