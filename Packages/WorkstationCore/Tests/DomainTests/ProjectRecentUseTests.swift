import Foundation
import Testing
@testable import Domain

@Suite("Projetos por uso mais recente")
struct ProjectRecentUseTests {
    private func date(_ seconds: Double) -> Date { Date(timeIntervalSince1970: 1_800_000_000 + seconds) }

    private func project(_ name: String, usedAt: Date? = nil) -> LocalProject {
        var project = LocalProject(directory: URL(fileURLWithPath: "/sintetico/\(name)"))
        project.lastUsedAt = usedAt
        return project
    }

    @Test("o último usado vem primeiro; sem uso fica no fim, na ordem original")
    func ordersByRecentUse() {
        let projects = [project("nunca-1"), project("antigo", usedAt: date(1)), project("EFG", usedAt: date(2)),
                        project("nunca-2"), project("ABC", usedAt: date(3))]
        #expect(projects.byRecentUse.map(\.name) == ["ABC", "EFG", "antigo", "nunca-1", "nunca-2"])
    }

    @Test("empate mantém a ordem original")
    func tiesAreStable() {
        let names = (0..<30).map { "p\($0)" }
        #expect(names.map { project($0, usedAt: date(0)) }.byRecentUse.map(\.name) == names)
    }

    @Test("a data é gravada, e um projeto antigo abre sem ela")
    func decoding() throws {
        let used = project("ABC", usedAt: date(5))
        let data = try JSONEncoder().encode(used)
        #expect(try JSONDecoder().decode(LocalProject.self, from: data) == used)
        var json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json["lastUsedAt"] = nil
        let old = try JSONDecoder().decode(LocalProject.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old.id == used.id && old.lastUsedAt == nil)
    }

    @Test("a data inicial vem das sessões do projeto e das mensagens do usuário, não do agente")
    func initialDate() {
        let target = project("ABC")
        let selection = AgentSelection(providerID: ConnectorID("fake"), modelID: "fake")
        func session(_ id: ProjectID?, created: Double, _ messages: [(Message.Role, Double)] = []) -> AgentSession {
            var session = AgentSession(title: "Sintética", project: "", selection: selection, projectID: id)
            session.createdAt = date(created)
            session.messages = messages.map { role, at in
                var message = Message(role: role, text: "Texto sintético")
                message.createdAt = date(at)
                return message
            }
            return session
        }
        let sessions = [session(target.id, created: 1, [(.user, 10), (.agent, 90), (.system, 95)]),
                        session(target.id, created: 5), session(ProjectID(), created: 99), session(nil, created: 99)]
        #expect(target.lastUse(in: sessions) == date(10))
        #expect(target.lastUse(in: [session(target.id, created: 20)]) == date(20))
        #expect(target.lastUse(in: []) == nil)
    }
}
