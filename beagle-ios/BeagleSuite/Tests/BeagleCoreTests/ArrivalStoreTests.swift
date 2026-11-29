import Testing
@testable import BeagleCore

struct ArrivalStoreTests {
    private let sintese = """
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
        #expect(ArrivalStore.soElevator(sintese) == "Dois fios **paralelos** que você ainda não conectou.")
    }

    @Test("Próximo movimento pega só o primeiro item, sem marcador nem negrito")
    func nextMove() {
        #expect(ArrivalStore.proximoMovimento(sintese) == "Escrever em uma frase o que liga os dois fios.")
    }

    @Test("Próximo movimento aceita lista numerada e falta de seção")
    func nextMoveVariants() {
        #expect(ArrivalStore.proximoMovimento("## Próximo movimento\n2) Ligar os fios") == "Ligar os fios")
        #expect(ArrivalStore.proximoMovimento("## Elevator\nSó isso.") == nil)
        #expect(ArrivalStore.proximoMovimento("## Próximo movimento\n\n## Outra\nx") == nil)
    }

    @Test("Leitura troca nomes internos do template e preserva o resto")
    func readingTitles() {
        let leitura = ArrivalStore.paraLeitura(sintese)
        #expect(leitura.contains("## Em uma frase"))
        #expect(leitura.contains("## Os fios"))
        #expect(!leitura.contains("Elevator"))
        #expect(!leitura.contains("Espinha"))
        #expect(leitura.contains("## Próximo movimento concreto"))
        #expect(leitura.contains("1. **Nomeação.**"))
    }
}
