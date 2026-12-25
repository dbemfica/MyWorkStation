import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

@MainActor
@Suite("Arquivos do projeto no menu @")
struct ProjectFilesControllerTests {
    private func settle(_ condition: () -> Bool) async {
        for _ in 0..<500 where !condition() { try? await Task.sleep(for: .milliseconds(3)) }
        #expect(condition())
    }

    @Test("lê a lista uma vez por abertura do menu, não a cada tecla")
    func oneReadPerOpening() async {
        let port = FakeProjectFiles(["/p": ["Alfa.swift", "Beta.swift"]])
        let files = ProjectFilesController(port: port)
        let id = SessionID()
        files.show("", in: "/p", for: id)
        await settle { files.results(for: id).count == 2 }
        for query in ["b", "be", "bet"] { files.show(query, in: "/p", for: id) }
        await settle { files.results(for: id).map(\.path) == ["Beta.swift"] }
        #expect(port.reads == ["/p"])
        files.close(for: id)
        #expect(files.results(for: id).isEmpty)
        files.show("", in: "/p", for: id)
        await settle { port.reads.count == 2 }
    }

    @Test("a lista que chega atrasada não aparece em outra sessão")
    func staleListIsDropped() async {
        let port = FakeProjectFiles(["/lenta": ["antigo.txt"], "/nova": ["novo.txt"]])
        port.hold("/lenta")
        let files = ProjectFilesController(port: port)
        let old = SessionID(), new = SessionID()
        files.show("", in: "/lenta", for: old)
        await settle { port.reads == ["/lenta"] }
        files.show("", in: "/nova", for: new)
        await settle { files.results(for: new).map(\.path) == ["novo.txt"] }
        port.release("/lenta")
        try? await Task.sleep(for: .milliseconds(40))
        #expect(files.results(for: new).map(\.path) == ["novo.txt"])
        #expect(files.results(for: old).isEmpty)
    }

    @Test("o cache respeita o limite de bytes")
    func cacheIsBounded() async {
        let port = FakeProjectFiles(["/a": ["a.txt"], "/b": ["b.txt"]])
        let files = ProjectFilesController(port: port, cacheLimit: 1)
        let id = SessionID()
        files.show("", in: "/a", for: id)
        await settle { !files.results(for: id).isEmpty }
        #expect(files.cachedDirectories.isEmpty)
    }
}
