import Foundation
import Domain
import Application

extension AzureDevOpsConnector: RefinementCardPort {
    static let criteriaField = "Microsoft.VSTS.Common.AcceptanceCriteria"
    /// Em alguns processos, o texto do bug fica nos passos de reprodução.
    static let descriptionFields = ["System.Description", "Microsoft.VSTS.TCM.ReproSteps"]
    /// A API de comentários só existe como prévia.
    private static let commentsVersion = "7.1-preview.4"

    /// Item e comentários em pedidos separados: sem os comentários, o card ainda pode ser refinado.
    public func refinementCard(_ reference: RefinementCardReference) async throws -> RefinementCard {
        let project = try checkedProject(reference.scope ?? "")
        let json = try await get("wit/workitems/\(reference.number)", in: project, query: [("$expand", "relations")], scope: .work)
        guard let item = workItem(json), item.number == reference.number else { throw Self.unexpected }
        let fields = json["fields"]
        var list: JSONValue?
        do {
            list = try await request("GET", "wit/workItems/\(reference.number)/comments", in: project,
                                     query: [("$top", String(RefinementCard.commentLimit)), ("order", "desc")], scope: .work,
                                     version: Self.commentsVersion)
        } catch is CancellationError {
            throw CancellationError()
        } catch {}
        let comments = (list?["comments"]?.array ?? []).map {
            RefinementCard.Comment(author: $0["createdBy"]?["displayName"]?.string ?? "autor desconhecido", date: Self.date($0["createdDate"]),
                                   text: Self.plainText($0["text"]?.string ?? ""))
        }
        var reference = reference
        reference.title = item.title
        reference.link = item.url ?? reference.link
        let text = Self.descriptionFields.lazy.compactMap { fields?[$0]?.string }.map(Self.plainText).first { !$0.isEmpty }
        let attachments = (json["relations"]?.array ?? []).filter { $0["rel"]?.string == "AttachedFile" }.map {
            RefinementCard.Attachment(name: $0["attributes"]?["name"]?.string ?? "sem nome", type: nil,
                                      size: $0["attributes"]?["resourceSize"]?.number.map { Int($0) })
        }
        var card = RefinementCard(reference: reference, title: item.title, text: text ?? "",
                                  criteria: fields?[Self.criteriaField]?.string.map(Self.plainText)?.nonEmpty, state: item.state, type: item.kind,
                                  version: item.revision.map(String.init) ?? "", comments: comments, attachments: attachments,
                                  totalComments: list?["totalCount"]?.number.map { max(Int($0), comments.count) })
        card.limits.commentsUnavailable = list == nil
        return card
    }
}
