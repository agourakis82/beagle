//
//  LocalFloorSpeechGateTests.swift
//  On-device floor and last-mile speech gate tests.
//

import Testing
import Foundation
@testable import BeagleCore

@Test("string de erro NÃO é fala")
func errorStringIsNotSpeech() {
    #expect(!LocalFloor.isValidSpeech("Failed to authenticate. API Error: 401 Invalid bearer token"))
    #expect(!LocalFloor.isValidSpeech("Local model error: The operation couldn't be completed"))
    #expect(!LocalFloor.isValidSpeech("No response received."))
    #expect(!LocalFloor.isValidSpeech("<html><title>502 Bad Gateway</title></html>"))
    #expect(!LocalFloor.isValidSpeech(""))
    #expect(!LocalFloor.isValidSpeech(nil))
}

@Test("fala legítima dele SOBRE um erro passa")
func speechAboutErrorPasses() {
    let t = "Aquilo que você viu na tela ontem, o 401, era eu mandando um texto de guarda "
        + "no lugar da credencial. O servidor recusou e o erro virou a minha fala. "
        + "A culpa é minha, não sua, e já está consertado."
    #expect(LocalFloor.isValidSpeech(t))
}

@Test("fala curta e humana passa")
func shortHumanSpeechPasses() {
    #expect(LocalFloor.isValidSpeech("Estou aqui com você."))
}

@Test("sem rede tem frase própria, e ela não promete voltar já")
func offlineFallbackMessage() {
    let f = LocalFloor.fallbackMessage(.offline)
    #expect(f.contains("sem alcance"))
    #expect(!f.lowercased().contains("já volto"))
}

@Test("cada motivo tem frase distinta — dizer a coisa certa importa")
func distinctReasons() {
    let fs = [LocalFloor.fallbackMessage(.offline), LocalFloor.fallbackMessage(.serverSilent),
              LocalFloor.fallbackMessage(.localModelFailed), LocalFloor.fallbackMessage(.unknown)]
    #expect(Set(fs).count == 4)
    for f in fs { #expect(f.count > 60) }
}

@Test("sem rede vence qualquer erro na classificação")
func offlineOverridesError() {
    let error = NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut)
    #expect(LocalFloor.reason(for: error, isOnline: false) == .offline)
    #expect(LocalFloor.reason(for: error, isOnline: true) == .serverSilent)
}

@Test("nenhuma frase do chão é reprovada pelo próprio portão")
func floorMessagesPassGate() {
    for reason in [LocalFloor.Reason.offline, .serverSilent, .localModelFailed, .unknown] {
        #expect(LocalFloor.isValidSpeech(LocalFloor.fallbackMessage(reason)), "o chão não pode se autocensurar")
    }
}
