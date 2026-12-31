import Foundation
import Domain
import Application

extension GitHubConnector: RefinementCardPort {
    /// Descrição e comentários em pedidos separados: sem os comentários, a issue ainda pode ser refinada.
    public func refinementCard(_ reference: RefinementCardReference) async throws -> RefinementCard {
        let repository = reference.scope ?? ""
        try Self.checkScope(repository)
        let view = ["issue", "view", String(reference.number), "-R", repository, "--json"]
        let json = try await ghJSON(view + ["number,title,state,updatedAt,url,body"], scope: repository)
        guard json["number"]?.number.map({ Int($0) }) == reference.number else {
            throw WorkError.failed(NormalizedError(code: "github-parse", message: AppText("adapters.unexpectedResponseFromGh", "Resposta inesperada do gh.")))
        }
        var comments: [RefinementCard.Comment]?
        do {
            comments = (try await ghJSON(view + ["comments"], scope: repository))["comments"]?.array?.map {
                .init(author: $0["author"]?["login"]?.string ?? "autor desconhecido", date: Self.date($0["createdAt"]), text: $0["body"]?.string ?? "")
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {}
        let body = CardBlock.removing(from: json["body"]?.string ?? "", format: .markdown)
        var reference = reference
        reference.title = json["title"]?.string ?? reference.title
        reference.link = json["url"]?.string.flatMap(URL.init(string:)) ?? reference.link
        var card = RefinementCard(reference: reference, title: reference.title, text: body, criteria: nil,
                                  state: json["state"]?.string?.lowercased() == "closed" ? "Fechada" : "Aberta", type: "Issue",
                                  version: json["updatedAt"]?.string ?? "", comments: comments ?? [],
                                  attachments: Self.attachments(in: [body] + (comments ?? []).map(\.text)))
        card.limits.commentsUnavailable = comments == nil
        return card
    }

    /// No GitHub, anexo é um link dentro do texto. O conteúdo não é baixado.
    private static func attachments(in texts: [String]) -> [RefinementCard.Attachment] {
        let pattern = /(?:\[([^\]\n]*)\]\()?(https:\/\/(?:github\.com\/user-attachments\/(?:assets|files)|user-images\.githubusercontent\.com)\/[^\s)"'>]+)/
        var seen: Set<Substring> = []
        return texts.flatMap { $0.matches(of: pattern) }.compactMap { match in
            guard seen.insert(match.2).inserted else { return nil }
            let label = match.1.map(String.init) ?? ""
            return .init(name: label.isEmpty ? String(match.2.split(separator: "/").last ?? match.2) : label, type: nil, size: nil)
        }
    }
}

extension GitHubConnector: RefinementCardWritingPort {
    public func cardSource(_ reference: RefinementCardReference) async throws -> RefinementCardSource {
        let repository = reference.scope ?? ""
        let issue = try await issue(repository: repository, number: reference.number)
        var isPublic: Bool?
        do {
            isPublic = try await ghJSON(["repo", "view", repository, "--json", "isPrivate"], scope: repository)["isPrivate"]?.bool.map { !$0 }
        } catch is CancellationError {
            throw CancellationError()
        } catch {}
        return RefinementCardSource(reference: reference, original: issue.body ?? "", format: .markdown, version: "", isPublic: isPublic)
    }

    /// O `gh` não grava com condição: entre a última releitura e a gravação, uma edição de outra pessoa pode ser
    /// sobrescrita. O intervalo é de instantes, e o histórico de edições do GitHub guarda o texto anterior.
    public func write(_ text: String, to source: RefinementCardSource) async throws {
        let current = try await issue(repository: source.reference.scope ?? "", number: source.reference.number)
        guard current.body ?? "" == source.original else { throw WorkError.conflict }
        try await updateIssue(current, IssueEdit(title: current.title, body: text, labels: current.labels.map(\.name)))
    }
}
