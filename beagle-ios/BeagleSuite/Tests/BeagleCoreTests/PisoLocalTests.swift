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
}
