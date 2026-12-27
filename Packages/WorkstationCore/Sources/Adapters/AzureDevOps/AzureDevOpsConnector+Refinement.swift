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
        let field = Self.descriptionField(fields, kind: item.kind)
        let text = Self.plainText(CardBlock.removing(from: fields?[field]?.string ?? "", format: Self.format(of: field, in: json)))
        let attachments = (json["relations"]?.array ?? []).filter { $0["rel"]?.string == "AttachedFile" }.map {
            RefinementCard.Attachment(name: $0["attributes"]?["name"]?.string ?? "sem nome", type: nil,
                                      size: $0["attributes"]?["resourceSize"]?.number.map { Int($0) })
        }
        var card = RefinementCard(reference: reference, title: item.title, text: text,
                                  criteria: fields?[Self.criteriaField]?.string.map(Self.plainText)?.nonEmpty, state: item.state, type: item.kind,
                                  version: item.revision.map(String.init) ?? "", comments: comments, attachments: attachments,
                                  totalComments: list?["totalCount"]?.number.map { max(Int($0), comments.count) })
        card.limits.commentsUnavailable = list == nil
        return card
    }
}

extension AzureDevOpsConnector: RefinementCardWritingPort {
    /// Campo com texto; sem nenhum, o que o formulário do tipo mostra.
    static func descriptionField(_ fields: JSONValue?, kind: String) -> String {
        descriptionFields.first { !plainText(fields?[$0]?.string ?? "").isEmpty } ?? descriptionFields[kind == "Bug" ? 1 : 0]
    }

    /// Só os campos já convertidos para Markdown aparecem em `multilineFieldsFormat`. A documentação não garante que
    /// comentários HTML sobrevivam à gravação, por isso os marcadores ficam à vista.
    static func format(of field: String, in json: JSONValue) -> CardBlock.Format {
        let formats = json["multilineFieldsFormat"]?.objectValues ?? [:]
        let value = formats.first { $0.key.caseInsensitiveCompare(field) == .orderedSame }?.value.string
        return value?.caseInsensitiveCompare("Markdown") == .orderedSame ? .visibleMarkdown : .html
    }

    public func cardSource(_ reference: RefinementCardReference) async throws -> RefinementCardSource {
        let json = try await get("wit/workitems/\(reference.number)", in: try checkedProject(reference.scope ?? ""), scope: .work)
        guard let item = workItem(json), item.number == reference.number, let revision = item.revision else { throw Self.unexpected }
        let field = Self.descriptionField(json["fields"], kind: item.kind)
        return RefinementCardSource(reference: reference, original: json["fields"]?[field]?.string ?? "", format: Self.format(of: field, in: json),
                                    field: field, version: String(revision))
    }

    /// O teste de `/rev` faz o serviço recusar a gravação inteira se o card mudou.
    public func write(_ text: String, to source: RefinementCardSource) async throws {
        guard let revision = Double(source.version), let field = source.field, Self.descriptionFields.contains(field) else { throw Self.unexpected }
        _ = try await write("PATCH", "wit/workitems/\(source.reference.number)", in: try checkedProject(source.reference.scope ?? ""),
                            [["op": "test", "path": "/rev", "value": .number(revision)], Self.set(field, text)])
    }
}
