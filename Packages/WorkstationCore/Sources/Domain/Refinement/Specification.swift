import Foundation

/// Seções fixas da especificação, na ordem em que o agente deve entregá-las.
public enum SpecificationSection: Int, CaseIterable, Hashable, Sendable, Codable {
    case goal, scope, functional, nonFunctional, flows, evidence, decisions, blocking, acceptance, plan

    public var title: String {
        switch self {
        case .goal: "Objetivo"
        case .scope: "Escopo"
        case .functional: "Requisitos funcionais"
        case .nonFunctional: "Requisitos não funcionais"
        case .flows: "Fluxos e regras"
        case .evidence: "Evidências e dependências"
        case .decisions: "Decisões"
        case .blocking: "Pendências bloqueantes"
        case .acceptance: "Critérios de aceite"
        case .plan: "Plano e testes"
        }
    }

    /// O que a seção deve trazer; entra nas instruções do agente.
    public var guidance: String {
        switch self {
        case .goal: "problema e resultado esperado"
        case .scope: "o que está incluído e o que está excluído"
        case .functional: "uma lista com `RF-001`, `RF-002`… no começo de cada item, com a origem: card, usuário, código ou decisão delegada"
        case .nonFunctional: "ou o motivo de não se aplicarem"
        case .flows: "fluxo principal, validações, estados vazios, erros e casos limite"
        case .evidence: "caminhos relativos, contratos existentes e suposições"
        case .decisions: "perguntas respondidas e decisões delegadas, com justificativa"
        case .blocking: "uma lista ou exatamente `Nenhuma`"
        case .acceptance: "uma lista com `CA-01`, `CA-02`… no começo de cada item, cada um citando pelo menos um `RF`"
        case .plan: "etapas, arquivos previstos, testes e riscos"
        }
    }

    /// Reconhece o título com ou sem numeração, ênfase e acentos.
    init?(heading: String) {
        let trimmed = heading.trimmingCharacters(in: CharacterSet(charactersIn: " *_`:"))
        let plain = trimmed.replacing(/^\d+\s*[.):–—-]?\s*/, with: "").trimmingCharacters(in: CharacterSet(charactersIn: " *_`:"))
        guard let match = Self.allCases.first(where: { plain.compare($0.title, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame })
        else { return nil }
        self = match
    }
}

/// Especificação em Markdown separada pelos títulos conhecidos.
public struct Specification: Hashable, Sendable {
    public struct Part: Hashable, Sendable {
        public var section: SpecificationSection
        public var markdown: String
    }
    public private(set) var parts: [Part] = []

    public init(_ text: String) {
        var fence: (marker: Character, length: Int)?
        var lines: [Substring] = []
        func close(_ parts: inout [Part]) {
            if !parts.isEmpty {
                parts[parts.count - 1].markdown = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            }
            lines = []
        }
        for line in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let kind = MarkdownLine.classify(line)
            if case let .fence(marker, length, info) = kind {
                if let open = fence {
                    if marker == open.marker, length >= open.length, info.isEmpty { fence = nil }
                } else {
                    fence = (marker, length)
                }
            } else if fence == nil, case let .heading(_, title) = kind, let section = SpecificationSection(heading: title) {
                close(&parts)
                parts.append(Part(section: section, markdown: ""))
                continue
            }
            lines.append(line)
        }
        close(&parts)
    }

    public func content(of section: SpecificationSection) -> String? { parts.first { $0.section == section }?.markdown }

    /// O texto traz ao menos um dos títulos fixos; sem nenhum, é uma resposta comum do agente.
    public static func looksLikeOne(_ text: String) -> Bool { !Specification(text).parts.isEmpty }
}

/// O que falta para a especificação poder ser aprovada.
public enum SpecificationIssue: Hashable, Sendable, Codable {
    case missingSection(SpecificationSection)
    case emptySection(SpecificationSection)
    case duplicatedSection(SpecificationSection)
    case outOfOrder(SpecificationSection)
    case noRequirements
    case noCriteria
    case duplicatedID(String)
    case unlinkedCriterion(String)
    case unknownRequirement(criterion: String, requirement: String)
    case blocking([String])

    public var message: AppText {
        switch self {
        case .missingSection(let section): AppText("domain.theTitleSectionIsMissing", "Falta a seção “\(section.title)”.", section.title)
        case .emptySection(let section): AppText("domain.theTitleSectionIsEmpty", "A seção “\(section.title)” está vazia.", section.title)
        case .duplicatedSection(let section): AppText("domain.theTitleSectionAppearsMoreThan", "A seção “\(section.title)” aparece mais de uma vez.", section.title)
        case .outOfOrder(let section): AppText("domain.theTitleSectionIsOutOf", "A seção “\(section.title)” está fora de ordem.", section.title)
        case .noRequirements: AppText("domain.noFunctionalRequirementHasAnRf", "Nenhum requisito funcional tem identificador RF.")
        case .noCriteria: AppText("domain.noAcceptanceCriterionHasACa", "Nenhum critério de aceite tem identificador CA.")
        case .duplicatedID(let id): AppText("domain.theIdentifierIdIsRepeated", "O identificador \(id) se repete.", id)
        case .unlinkedCriterion(let id): AppText("domain.criterionIdDoesntReferenceAnyRf", "O critério \(id) não cita nenhum requisito RF.", id)
        case .unknownRequirement(let criterion, let requirement): AppText("domain.criterionCriterionReferencesRequirementWhichDoesnt", "O critério \(criterion) cita \(requirement), que não existe.", criterion, requirement)
        case .blocking(let items): items.count == 1 ? AppText("domain.blockingItemItems", "Pendência bloqueante: \(items[0])", items[0]) : AppText("domain.blockingItemsJoined", "Pendências bloqueantes: \(items.joined(separator: "; "))", items.joined(separator: "; "))
        }
    }

    public var isBlockingQuestion: Bool { if case .blocking = self { true } else { false } }
}

/// Confere a forma da especificação, não a qualidade do conteúdo.
public enum SpecificationValidator {
    public static func issues(in text: String) -> [SpecificationIssue] {
        let parts = Specification(text).parts
        var issues: [SpecificationIssue] = []
        var seen: Set<SpecificationSection> = []
        var contents: [SpecificationSection: [String]] = [:]
        var order: [SpecificationSection] = []
        for part in parts {
            guard seen.insert(part.section).inserted else {
                issues.append(.duplicatedSection(part.section))
                continue
            }
            order.append(part.section)
            contents[part.section] = lines(of: MarkdownParser.parse(part.markdown))
        }
        for section in SpecificationSection.allCases {
            guard let lines = contents[section] else {
                issues.append(.missingSection(section))
                continue
            }
            if lines.isEmpty { issues.append(.emptySection(section)) }
        }
        issues += misplaced(order).map(SpecificationIssue.outOfOrder)

        let requirements = entries("RF", in: contents[.functional] ?? [])
        if contents[.functional]?.isEmpty == false, requirements.isEmpty { issues.append(.noRequirements) }
        issues += repeated(requirements).map(SpecificationIssue.duplicatedID)
        let known = Set(requirements.map(\.number))

        let criteria = entries("CA", in: contents[.acceptance] ?? [])
        if contents[.acceptance]?.isEmpty == false, criteria.isEmpty { issues.append(.noCriteria) }
        issues += repeated(criteria).map(SpecificationIssue.duplicatedID)
        for criterion in criteria {
            let cited = citations(in: criterion.text)
            if cited.isEmpty { issues.append(.unlinkedCriterion(criterion.id)) }
            for requirement in cited where !known.isEmpty && !known.contains(requirement.number) {
                issues.append(.unknownRequirement(criterion: criterion.id, requirement: requirement.id))
            }
        }
        if let pending = contents[.blocking], !pending.isEmpty, !isNone(pending) { issues.append(.blocking(pending)) }
        return issues
    }

    // MARK: Internos

    private struct Entry { var id: String; var number: Int; var text: String }

    /// Texto de cada linha visível, com os itens aninhados logo depois do pai. Código entra como uma linha só.
    private static func lines(of blocks: [MarkdownBlock]) -> [String] {
        blocks.flatMap { block -> [String] in
            switch block {
            case .heading(_, let text): return [text]
            case .paragraph(let text): return text.split(whereSeparator: \.isNewline).map(String.init)
            case .codeBlock(_, let code): return code.isEmpty ? [] : [" " + code]
            case .list(_, _, let items):
                return items.flatMap { ($0.text.isEmpty ? [] : $0.text.split(whereSeparator: \.isNewline).map(String.init)) + lines(of: $0.children) }
            case .quote(let inner): return lines(of: inner)
            case .table(_, _, let rows): return rows.map { $0.joined(separator: " | ") }
            case .thematicBreak: return []
            }
        }
    }

    /// Itens que começam com o identificador; as linhas seguintes pertencem ao item até o próximo.
    private static func entries(_ prefix: String, in lines: [String]) -> [Entry] {
        var entries: [Entry] = []
        for line in lines {
            let start = line.drop { "*_`[(".contains($0) }
            let digits = start.dropFirst(prefix.count + 1).prefix { $0.isASCII && $0.isNumber }
            if start.hasPrefix(prefix + "-"), let number = Int(digits) {
                entries.append(Entry(id: "\(prefix)-\(digits)", number: number, text: line))
            } else if !entries.isEmpty {
                entries[entries.count - 1].text += "\n" + line
            }
        }
        return entries
    }

    private static func citations(in text: String) -> [Entry] {
        var seen: Set<Int> = []
        return text.matches(of: /\bRF-(\d+)/).compactMap { match in
            guard let number = Int(match.1), seen.insert(number).inserted else { return nil }
            return Entry(id: String(match.0), number: number, text: "")
        }
    }

    private static func repeated(_ entries: [Entry]) -> [String] {
        var seen: Set<Int> = [], reported: Set<Int> = []
        return entries.filter { !seen.insert($0.number).inserted && reported.insert($0.number).inserted }.map(\.id)
    }

    /// Seções que quebram a ordem: cada uma que aparece depois de outra que deveria vir mais tarde.
    private static func misplaced(_ order: [SpecificationSection]) -> [SpecificationSection] {
        var highest = -1
        return order.filter { section in
            defer { highest = max(highest, section.rawValue) }
            return section.rawValue < highest
        }
    }

    private static func isNone(_ lines: [String]) -> Bool {
        lines.count == 1 && lines[0].trimmingCharacters(in: CharacterSet(charactersIn: " *_`.")) == "Nenhuma"
    }
}
