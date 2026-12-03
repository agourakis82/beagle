import Testing
@testable import BeagleCore

struct ArrivalStoreTests {
    private let synthesisSample = """
    ## Elevator
    Dois fios **paralelos** que você ainda não conectou.

    ## Espinha
    1. **Nomeação.** Você registra os filhos por nome.

    ## Próximo movimento concreto
    - **Escrever** em uma frase o que liga os dois fios.
    - Segundo item que não entra.
    """

    @Test("Elevator sai sem título e sem as outras seções")
    func elevatorOnly() {
        #expect(ArrivalStore.extractElevatorSection(synthesisSample) == "Dois fios **paralelos** que você ainda não conectou.")
    }

    @Test("Próximo movimento pega só o primeiro item, sem marcador nem negrito")
    func nextMove() {
        #expect(ArrivalStore.nextMove(synthesisSample) == "Escrever em uma frase o que liga os dois fios.")
    }

    @Test("Próximo movimento aceita lista numerada e falta de seção")
    func nextMoveVariants() {
        #expect(ArrivalStore.nextMove("## Próximo movimento\n2) Ligar os fios") == "Ligar os fios")
        #expect(ArrivalStore.nextMove("## Elevator\nSó isso.") == nil)
        #expect(ArrivalStore.nextMove("## Próximo movimento\n\n## Outra\nx") == nil)
    }

    @Test("Leitura troca nomes internos do template e preserva o resto")
    func readingTitles() {
        let formatted = ArrivalStore.formatForReading(synthesisSample)
        #expect(formatted.contains("## Em uma frase"))
        #expect(formatted.contains("## Os fios"))
        #expect(!formatted.contains("Elevator"))
        #expect(!formatted.contains("Espinha"))
        #expect(formatted.contains("## Próximo movimento concreto"))
        #expect(formatted.contains("1. **Nomeação.**"))
    }
}
