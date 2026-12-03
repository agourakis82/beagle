import Foundation
import Testing
@testable import BeagleCore

/// Guards the 2026-11-29 kill switch: the bundled-base lookup returned another drug's label
/// as a verbatim citation, so it must stay off until matching is fixed and tested.
struct DrugInsertStoreSafetyTests {
    /// The real database shipped in the app bundle (BeagleCockpit/Resources/bula.sqlite).
    private static let bundledBase: URL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()          // BeagleCoreTests
        .deletingLastPathComponent()          // Tests
        .deletingLastPathComponent()          // BeagleSuite
        .appendingPathComponent("Sources/BeagleCockpit/Resources/bula.sqlite")

    @Test("Consulta de bula está desligada")
    func killSwitchIsOff() {
        #expect(DrugInsertStore.isDrugLookupEnabled == false)
    }

    @Test("Casos que devolviam a bula de outro fármaco agora devolvem nil", arguments: [
        "cloridrato de metformina",   // virava amitriptilina
        "insulina glargina",          // virava insulina aspart
        "insulina NPH",
        "o sistema tá lento",         // frase casual que puxava uma bula
    ])
    func formerlyWrongLookupsReturnNil(_ query: String) throws {
        try #require(FileManager.default.fileExists(atPath: Self.bundledBase.path))
        let store = DrugInsertStore(url: Self.bundledBase)
        #expect(store.isAvailable, "a base real precisa abrir para o teste valer")
        #expect(store.queryDrugInsert(query) == nil)
    }

    @Test("Sugestão por nome continua disponível (só nomes, sem texto clínico)")
    func nameSuggestionsStillWork() throws {
        try #require(FileManager.default.fileExists(atPath: Self.bundledBase.path))
        let store = DrugInsertStore(url: Self.bundledBase)
        #expect(!store.suggestSimilarDrugs("metformina").isEmpty)
    }
}
