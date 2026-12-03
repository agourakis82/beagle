import Testing
@testable import BeagleCore

struct LocalFloorTests {
    @Test("Fonte do chão ida e volta para todo motivo")
    func sourceRoundTrip() {
        for reason in [LocalFloor.Reason.offline, .serverSilent, .localModelFailed, .unknown] {
            #expect(LocalFloor.reason(fromSource: LocalFloor.sourceTag(reason)) == reason)
        }
    }

    @Test("Fala de verdade nunca é lida como chão")
    func realSpeechIsNotFloor() {
        #expect(LocalFloor.reason(fromSource: nil) == nil)
        #expect(LocalFloor.reason(fromSource: "cloud-stream") == nil)
        #expect(LocalFloor.reason(fromSource: "physiome") == nil)
        #expect(LocalFloor.reason(fromSource: "piso-localizado") == nil)
    }

    @Test("Motivo desconhecido ou ausente cai em .unknown")
    func unknownReason() {
        #expect(LocalFloor.reason(fromSource: "piso-local:qualquercoisa") == .unknown)
        #expect(LocalFloor.reason(fromSource: "piso-local") == .unknown)
    }

    @Test("Rótulo curto, em português, para cada motivo")
    func labels() {
        #expect(LocalFloor.label(.offline) == "sem rede")
        #expect(LocalFloor.label(.serverSilent) == "servidor não respondeu")
    }

    @Test("Chão do servidor: só model == \"floor\" exato, ou degraded sem modelo")
    func serverFloor() {
        #expect(LocalFloor.isServerFloor(model: "floor", degraded: nil))
        #expect(LocalFloor.isServerFloor(model: "floor", degraded: true))
        #expect(LocalFloor.isServerFloor(model: nil, degraded: true))
        #expect(!LocalFloor.isServerFloor(model: "glm-5.2", degraded: false))
        #expect(!LocalFloor.isServerFloor(model: "glm-5.2", degraded: nil))
        #expect(!LocalFloor.isServerFloor(model: nil, degraded: nil))
        #expect(!LocalFloor.isServerFloor(model: nil, degraded: false))
        #expect(!LocalFloor.isServerFloor(model: "floor-model-x", degraded: nil))
        // Fallback L2 do servidor: degraded, mas fala real de um modelo local.
        #expect(!LocalFloor.isServerFloor(model: "qwen3-32b", degraded: true))
    }

    @Test("FloorMarker começa desmarcado e guarda a marca")
    func floorMark() {
        let marker = LocalFloor.FloorMarker()
        #expect(!marker.isMarked)
        marker.mark()
        #expect(marker.isMarked)
    }

    @Test("Resumo episódico ignora frases do chão em turnos anteriores")
    func rollingSummaryExcludesFloorReplies() {
        let msgs = [
            ChatMessage(role: .user, content: "Oi Beagle"),
            ChatMessage(role: .assistant, content: LocalFloor.fallbackMessage(.offline), source: LocalFloor.sourceTag(.offline)),
            ChatMessage(role: .user, content: "Agora voltou"),
            ChatMessage(role: .assistant, content: "Tô aqui contigo.", source: "cloud-stream"),
        ]
        let slice = ConversationStore.rollingSummarySlice(from: msgs[0..<msgs.count])
        #expect(slice.count == 3)
        #expect(!slice.contains(where: { $0.content == LocalFloor.fallbackMessage(.offline) }))
        #expect(slice.last?.content == "Tô aqui contigo.")
    }
}
