//
//  DrugInsertStore.swift
//  BeagleCore
//
//  Offline SQLite clinical reference engine for FDA/DailyMed package inserts (`bula.sqlite`)
//  and Brazilian Ministry of Health clinical protocols (PCDT / SUS).
//

import Foundation
import SQLite3

/// A verbatim excerpt from an approved drug package insert, paired with a verifiable citation.
public struct DrugInsertExcerpt: Sendable, Equatable {
    public let portugueseName: String
    public let genericName: String
    public let citation: String
    public let text: String

    public init(portugueseName: String, genericName: String, citation: String, text: String) {
        self.portugueseName = portugueseName
        self.genericName = genericName
        self.citation = citation
        self.text = text
    }
}

/// Offline clinical reference store backed by the bundled `bula.sqlite` database.
///
/// Its purpose is not to teach the model, but to supply a verbatim paragraph with a verifiable
/// source for copying clinical numbers accurately when offline.
public final class DrugInsertStore: @unchecked Sendable {
    public static let shared = DrugInsertStore()

    /// Disabled on 2026-11-29: prefix-only single-token matching returned the wrong drug's
    /// package insert as a verbatim citation (e.g. "cloridrato de metformina" -> amitriptilina,
    /// "insulina glargina" -> insulina aspart). Kept off until full-name + route/form matching
    /// is verified; PCDT FTS5 queries and `suggestSimilarDrugs` (names only) remain active.
    public static let isDrugLookupEnabled = false

    private struct DrugEntry {
        let id: Int64
        let portugueseName: String
        let genericName: String
        let brandNames: String
        let citation: String
    }

    private var db: OpaquePointer?
    private var drugs: [DrugEntry] = []
    public private(set) var isAvailable = false

    private convenience init() {
        self.init(url: Bundle.main.url(forResource: "bula", withExtension: "sqlite")
            ?? Bundle(for: DrugInsertStore.self).url(forResource: "bula", withExtension: "sqlite"))
    }

    /// Opens a specific SQLite database file — used by tests against the bundled database.
    init(url: URL?) {
        guard let url else { return }
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return }
        loadIndex()
        isAvailable = !drugs.isEmpty
    }

    private func loadIndex() {
        var stmt: OpaquePointer?
        let sql = "SELECT id, nome_pt, generico, IFNULL(marcas,''), citacao FROM farmaco"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        while sqlite3_step(stmt) == SQLITE_ROW {
            drugs.append(DrugEntry(
                id: sqlite3_column_int64(stmt, 0),
                portugueseName: Self.columnText(stmt, 1),
                genericName: Self.columnText(stmt, 2),
                brandNames: Self.columnText(stmt, 3),
                citation: Self.columnText(stmt, 4)
            ))
        }
    }

    private static func columnText(_ stmt: OpaquePointer?, _ index: Int32) -> String {
        guard let cString = sqlite3_column_text(stmt, index) else { return "" }
        return String(cString: cString)
    }

    // Stopwords that would prefix-match drug names without being dosage queries
    // (e.g. "para o paciente" matching paracetamol).
    private static let stopwords: Set<String> = [
        "para", "pare", "parar", "paciente", "pacientes", "dose", "doses", "dosagem",
        "quanto", "quando", "quantos", "como", "onde", "porque", "pode", "posso",
        "podia", "fazer", "faco", "tenho", "estou", "esta", "esse", "essa", "isso",
        "aqui", "agora", "hoje", "noite", "manha", "tarde", "mais", "menos", "muito",
        "pouco", "sobre", "ainda", "meu", "minha", "seu", "sua", "nao", "sim", "tudo",
        "nada", "algum", "alguma", "plantao", "hospital", "leito", "anos", "idade",
        "peso", "kilo", "quilo", "hora", "horas", "dias", "semana", "mesmo", "melhor",
        "pior", "certo", "errado", "duvida", "ajuda", "preciso", "queria", "acho"
    ]

    // Query pattern -> package insert section + focus regex for windowing
    private static let sectionTriggers: [(queryPattern: String, sectionKey: String, focusPattern: String?)] = [
        ("renal|clcr|cl cr|creatinin|dialis|tfg|clearance|nefro", "use_in_specific_populations",
         "renal impairment|creatinine clearance|crcl|dialysis"),
        ("hepat|cirros|child pugh", "use_in_specific_populations", "hepatic impairment|liver"),
        ("gestan|gravid|gestacao|amament|lactan", "use_in_specific_populations", "pregnan|lactation|nursing"),
        ("idoso|geriatr", "use_in_specific_populations", "geriatric|elderly"),
        ("contraindic|nao pode usar", "contraindications", nil),
        ("interac|junto com|associad", "drug_interactions", nil),
        ("intoxic|superdos|overdose", "overdosage", nil)
    ]

    private static let windowLength = 1400
    private static let maxExcerptLength = 4200

    private func normalize(_ input: String) -> String {
        let folded = input.folding(options: [.diacriticInsensitive, .caseInsensitive],
                                   locale: Locale(identifier: "pt_BR"))
        return String(folded.map { ($0.isLetter || $0.isNumber) ? $0 : " " })
    }

    private func matches(_ regex: String, in text: String) -> Bool {
        text.range(of: regex, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Selects the character window with the highest dosage/adjustment density around `focusPattern`.
    private func bestWindow(in text: String, focus focusPattern: String?) -> String {
        let chars = Array(text)
        guard let focusPattern, !chars.isEmpty else { return String(chars.prefix(Self.windowLength)) }
        var matchOffsets: [Int] = []
        var searchRange = text.startIndex..<text.endIndex
        while let match = text.range(of: focusPattern, options: [.regularExpression, .caseInsensitive], range: searchRange) {
            matchOffsets.append(text.distance(from: text.startIndex, to: match.lowerBound))
            guard match.upperBound < text.endIndex else { break }
            searchRange = match.upperBound..<text.endIndex
        }
        guard !matchOffsets.isEmpty else { return String(chars.prefix(Self.windowLength)) }
        var best = ""
        var bestScore = -1
        for offset in matchOffsets {
            let start = max(0, offset - 350)
            let end = min(chars.count, start + Self.windowLength)
            let window = String(chars[start..<end])
            let doseCount = window.regexRanges(pattern: "\\d+(\\.\\d+)?\\s?(mg|mcg|units|mL)").count
            let renalCount = window.regexRanges(pattern: "creatinine clearance|crcl|renal impairment|dialysis").count
            let headingCount = window.regexRanges(pattern: "dose reduction|dosage adjustment|dosage in patients with|dosage modification").count
            let score = headingCount * 40 + doseCount * 3 + renalCount
            if score > bestScore {
                best = window
                bestScore = score
            }
        }
        return best
    }

    private func loadSections(for drugId: Int64) -> [String: (title: String, text: String)] {
        var result: [String: (String, String)] = [:]
        var stmt: OpaquePointer?
        let sql = "SELECT chave, titulo, texto FROM secao WHERE farmaco_id = ?"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return result }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, drugId)
        while sqlite3_step(stmt) == SQLITE_ROW {
            result[Self.columnText(stmt, 0)] = (Self.columnText(stmt, 1), Self.columnText(stmt, 2))
        }
        return result
    }

    /// Returns a verbatim package insert excerpt for `query`, or `nil` when unavailable or disabled.
    public func queryDrugInsert(_ query: String) -> DrugInsertExcerpt? {
        guard Self.isDrugLookupEnabled, isAvailable else { return nil }
        let normalizedQuery = normalize(query)
        let tokens = normalizedQuery.split(separator: " ").map(String.init)
            .filter { $0.count >= 4 && !Self.stopwords.contains($0) }
        guard !tokens.isEmpty else { return nil }

        var match: (score: Int, drug: DrugEntry)?
        for drug in drugs {
            var candidates = [drug.portugueseName, drug.genericName]
            candidates += drug.brandNames.split(separator: ",").map {
                $0.trimmingCharacters(in: .whitespaces)
            }
            for candidate in candidates {
                for word in normalize(candidate).split(separator: " ").map(String.init) where word.count >= 4 {
                    for token in tokens where word.hasPrefix(token) || token.hasPrefix(word) {
                        if match == nil || token.count > match!.score {
                            match = (token.count, drug)
                        }
                    }
                }
            }
        }
        guard let match else { return nil }
        let sections = loadSections(for: match.drug.id)

        var focusPattern: String?
        var extraSectionKey: String?
        for trigger in Self.sectionTriggers where matches(trigger.queryPattern, in: normalizedQuery) {
            focusPattern = trigger.focusPattern
            extraSectionKey = trigger.sectionKey
            break
        }

        var parts: [String] = []
        if let dose = sections["dosage_and_administration"] {
            parts.append("### Posologia e administração\n" + bestWindow(in: dose.text, focus: focusPattern))
        }
        if let extraSectionKey, let extra = sections[extraSectionKey] {
            parts.append("### \(extra.title)\n" + bestWindow(in: extra.text, focus: focusPattern))
        }
        if let boxedWarning = sections["boxed_warning"] {
            parts.append("### Advertência em tarja preta\n" + String(boxedWarning.text.prefix(600)))
        }
        guard !parts.isEmpty else { return nil }
        let body = String(parts.joined(separator: "\n\n").prefix(Self.maxExcerptLength))
        return DrugInsertExcerpt(
            portugueseName: match.drug.portugueseName,
            genericName: match.drug.genericName,
            citation: match.drug.citation,
            text: body
        )
    }

    /// A verbatim excerpt from a Brazilian Ministry of Health clinical protocol (PCDT), with document & page citation.
    public struct ClinicalProtocolExcerpt: Sendable, Equatable {
        public let text: String
        public let citation: String

        public init(text: String, citation: String) {
            self.text = text
            self.citation = citation
        }
    }

    private static let clinicalIntentRegex = try? NSRegularExpression(
        pattern: "\\b(dose|doses|posologia|dosagem|mg|mcg|ampola|comprimido|esquema|"
            + "tratamento|tratar|profilaxia|conduta|protocolo|ajuste|diluic|infus|"
            + "prescrev|prescric|receit|administr|via oral|intraveno|antibiotic|"
            + "quanto de|quantas|posso dar|pode dar)",
        options: [.caseInsensitive]
    )

    private func hasClinicalIntent(_ normalizedQuery: String) -> Bool {
        guard let regex = Self.clinicalIntentRegex else { return false }
        return regex.firstMatch(in: normalizedQuery, range: NSRange(normalizedQuery.startIndex..., in: normalizedQuery)) != nil
    }

    /// Queries Brazilian clinical protocols (PCDT) only when `query` expresses clinical management intent.
    public func queryClinicalProtocols(_ query: String, limit: Int = 2) -> [ClinicalProtocolExcerpt] {
        guard isAvailable else { return [] }
        guard hasClinicalIntent(normalize(query)) else { return [] }
        return queryClinicalProtocolsDirect(query, limit: limit)
    }

    /// Direct FTS5/BM25 query against Ministry of Health PCDTs for explicit clinical tool calls.
    public func queryClinicalProtocolsDirect(_ query: String, limit: Int = 3) -> [ClinicalProtocolExcerpt] {
        guard isAvailable else { return [] }
        let tokens = normalize(query).split(separator: " ").map(String.init)
            .filter { $0.count >= 4 && !Self.stopwords.contains($0) }
        guard !tokens.isEmpty else { return [] }
        let ftsExpression = tokens.prefix(8).map { "\"\($0)\"*" }.joined(separator: " OR ")

        var results: [ClinicalProtocolExcerpt] = []
        var stmt: OpaquePointer?
        let sql = """
            SELECT p.texto, p.citacao FROM pcdt_busca b
            JOIN pcdt p ON p.id = b.pcdt_id
            WHERE pcdt_busca MATCH ? ORDER BY bm25(pcdt_busca) LIMIT ?
            """
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(stmt, 1, ftsExpression, -1, SQLITE_TRANSIENT)
        sqlite3_bind_int(stmt, 2, Int32(min(limit, 20)))
        while sqlite3_step(stmt) == SQLITE_ROW {
            results.append(ClinicalProtocolExcerpt(
                text: Self.columnText(stmt, 0),
                citation: Self.columnText(stmt, 1)
            ))
        }
        return results
    }

    /// Suggests similar drug names from the local catalog when an exact lookup fails (names only).
    public func suggestSimilarDrugs(_ term: String, limit: Int = 8) -> [String] {
        guard isAvailable else { return [] }
        let normalizedTerm = normalize(term)
        let tokens = normalizedTerm.split(separator: " ").map(String.init)
            .filter { $0.count >= 3 && !Self.stopwords.contains($0) }
        guard !tokens.isEmpty else { return [] }

        var scored: [(score: Int, label: String)] = []
        var seen: Set<String> = []
        for drug in drugs {
            let label = "\(drug.portugueseName) (\(drug.genericName))"
            guard !seen.contains(label) else { continue }
            let target = normalize("\(drug.portugueseName) \(drug.genericName) \(drug.brandNames)")
            var score = 0
            for token in tokens {
                let prefix3 = String(token.prefix(3))
                if target.contains(token) {
                    score += token.count * 3
                } else if target.contains(prefix3) {
                    score += 2
                }
            }
            if score > 0 {
                seen.insert(label)
                scored.append((score, label))
            }
        }
        return scored
            .sorted { $0.score > $1.score }
            .prefix(limit)
            .map(\.label)
    }
}

private extension String {
    func regexRanges(pattern: String) -> [Range<String.Index>] {
        var out: [Range<String.Index>] = []
        var searchRange = startIndex..<endIndex
        while let match = range(of: pattern, options: [.regularExpression, .caseInsensitive], range: searchRange) {
            out.append(match)
            guard match.upperBound < endIndex else { break }
            searchRange = match.upperBound..<endIndex
        }
        return out
    }
}
