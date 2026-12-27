import Foundation

/// Itens da barra de contexto que podem ser refinados: os escolhidos no menu `#` desde o último envio aceito.
public enum RefinementEligibility {
    /// `picks` são os itens de contexto escolhidos no menu. Um item repetido conta uma vez.
    public static func cards(in context: [ContextItem], picks: Set<UUID>) -> [RefinementCardReference] {
        var seen: Set<String> = []
        return context.compactMap { item in
            guard picks.contains(item.id), let card = card(from: item), seen.insert(card.id).inserted else { return nil }
            return card
        }
    }

    private static func card(from item: ContextItem) -> RefinementCardReference? {
        guard let reference = SessionReferences.reference(from: item) else { return nil }
        let kind: RefinementCardReference.Kind
        switch (reference.kind, reference.source) {
        case (.issue, RepositoryReference.gitHub) where reference.repository != nil: kind = .issue
        case (.workItem, SessionReference.azure): kind = .workItem
        default: return nil
        }
        return RefinementCardReference(source: reference.source, kind: kind, number: reference.number, scope: reference.repository,
                                       title: reference.title ?? "", link: reference.link)
    }
}
