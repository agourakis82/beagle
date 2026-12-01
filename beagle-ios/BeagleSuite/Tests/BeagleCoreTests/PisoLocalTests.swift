import Testing
@testable import BeagleCore

struct PisoLocalTests {
    @Test("Fonte do chão ida e volta para todo motivo")
    func sourceRoundTrip() {
        for motivo in [PisoLocal.Motivo.semRede, .servidorMudo, .modeloLocal, .desconhecido] {
            #expect(PisoLocal.motivo(daFonte: PisoLocal.fonte(motivo)) == motivo)
        }
    }

    @Test("Fala de verdade nunca é lida como chão")
    func realSpeechIsNotFloor() {
        #expect(PisoLocal.motivo(daFonte: nil) == nil)
        #expect(PisoLocal.motivo(daFonte: "cloud-stream") == nil)
        #expect(PisoLocal.motivo(daFonte: "physiome") == nil)
        #expect(PisoLocal.motivo(daFonte: "piso-localizado") == nil)
    }

    @Test("Motivo desconhecido ou ausente cai em .desconhecido")
    func unknownReason() {
        #expect(PisoLocal.motivo(daFonte: "piso-local:qualquercoisa") == .desconhecido)
        #expect(PisoLocal.motivo(daFonte: "piso-local") == .desconhecido)
    }

    @Test("Rótulo curto, em português, para cada motivo")
    func labels() {
        #expect(PisoLocal.rotulo(.semRede) == "sem rede")
        #expect(PisoLocal.rotulo(.servidorMudo) == "servidor não respondeu")
    }

    @Test("Chão do servidor: só model == \"floor\" exato, ou degraded sem modelo")
    func serverFloor() {
        #expect(PisoLocal.ehChaoDoServidor(model: "floor", degraded: nil))
        #expect(PisoLocal.ehChaoDoServidor(model: "floor", degraded: true))
        #expect(PisoLocal.ehChaoDoServidor(model: nil, degraded: true))
        #expect(!PisoLocal.ehChaoDoServidor(model: "glm-5.2", degraded: false))
        #expect(!PisoLocal.ehChaoDoServidor(model: "glm-5.2", degraded: nil))
        #expect(!PisoLocal.ehChaoDoServidor(model: nil, degraded: nil))
        #expect(!PisoLocal.ehChaoDoServidor(model: nil, degraded: false))
        #expect(!PisoLocal.ehChaoDoServidor(model: "floor-model-x", degraded: nil))
        // Fallback L2 do servidor: degraded, mas fala real de um modelo local.
        #expect(!PisoLocal.ehChaoDoServidor(model: "qwen3-32b", degraded: true))
    }

    @Test("MarcaDoChao começa desmarcada e guarda a marca")
    func floorMark() {
        let marca = PisoLocal.MarcaDoChao()
        #expect(!marca.marcado)
        marca.marcar()
        #expect(marca.marcado)
    }

    @Test("Resumo episódico ignora frases do chão em turnos anteriores")
    func rollingSummaryExcludesFloorReplies() {
        let msgs = [
            ChatMessage(role: .user, content: "Oi Beagle"),
            ChatMessage(role: .assistant, content: PisoLocal.frase(.semRede), source: PisoLocal.fonte(.semRede)),
            ChatMessage(role: .user, content: "Agora voltou"),
            ChatMessage(role: .assistant, content: "Tô aqui contigo.", source: "cloud-stream"),
        ]
        let slice = ConversationStore.rollingSummarySlice(from: msgs[0..<msgs.count])
        #expect(slice.count == 3)
        #expect(!slice.contains(where: { $0.content == PisoLocal.frase(.semRede) }))
        #expect(slice.last?.content == "Tô aqui contigo.")
    }
}
