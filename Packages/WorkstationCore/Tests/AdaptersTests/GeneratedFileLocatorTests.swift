import Adapters
import Application
import Domain
import Foundation
import Testing

@Suite("Localização dos arquivos gerados") struct GeneratedFileLocatorTests {
    private let start = Date(timeIntervalSince1970: 1_000_000)

    /// Repositório sintético: `.git` é só uma pasta vazia e a sessão trabalha numa subpasta.
    private func withFolder(_ body: (URL) async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("gerados-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("app/saida"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent(".git"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try await body(root)
    }

    private func write(_ path: String, in root: URL, at date: Date) throws {
        let url = root.appendingPathComponent(path)
        try Data("sintético".utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: date, .creationDate: date], ofItemAtPath: url.path)
    }

    private func search(_ root: URL, changed: [String] = [], mentioned: [String] = [], since: Date?) -> GeneratedFileSearch {
        GeneratedFileSearch(directory: root.appendingPathComponent("app").path, changed: changed, mentioned: mentioned, startedAt: since)
    }

    @Test func resolvesFromTheRepositoryRootAndTheSessionFolder() async throws {
        try await withFolder { root in
            try write("app/saida/a.pdf", in: root, at: start)
            try write("app/b.xlsx", in: root, at: start)
            let files = await GeneratedFileLocator().locate(search(root, changed: ["app/saida/a.pdf"], mentioned: ["b.xlsx", "saida/a.pdf"], since: start))
            #expect(files.map(\.name) == ["a.pdf", "b.xlsx"])
            #expect(files.first?.byteCount == Data("sintético".utf8).count)
        }
    }

    @Test func mentionedFileMustHaveChangedInTheTurn() async throws {
        try await withFolder { root in
            try write("app/lido.pdf", in: root, at: start.addingTimeInterval(-3600))
            try write("app/novo.pdf", in: root, at: start.addingTimeInterval(5))
            let locator = GeneratedFileLocator()
            #expect(await locator.locate(search(root, mentioned: ["lido.pdf", "novo.pdf"], since: start)).map(\.name) == ["novo.pdf"])
            #expect(await locator.locate(search(root, mentioned: ["novo.pdf"], since: nil)).isEmpty, "sem o horário do turno não há como saber")
        }
    }

    @Test func ignoresMissingFilesAndFolders() async throws {
        try await withFolder { root in
            try FileManager.default.createDirectory(at: root.appendingPathComponent("app/pasta.zip"), withIntermediateDirectories: true)
            let files = await GeneratedFileLocator().locate(search(root, changed: ["app/pasta.zip", "sumiu.pdf"], mentioned: ["pasta.zip"], since: .distantPast))
            #expect(files.isEmpty)
        }
    }

    @Test func resolvesAnyChangedFileForCopying() async throws {
        try await withFolder { root in
            try write("app/main.swift", in: root, at: start)
            let folder = root.appendingPathComponent("app").path
            let url = await GeneratedFileLocator().resolve("app/main.swift", from: folder)
            #expect(url?.lastPathComponent == "main.swift")
            #expect(await GeneratedFileLocator().resolve("app/outro.swift", from: folder) == nil)
        }
    }

    @Test func readsTheSizeOfImagesOnly() async throws {
        try await withFolder { root in
            let png = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aC1sAAAAASUVORK5CYII="))
            try png.write(to: root.appendingPathComponent("app/certa.png"))
            try write("app/corrompida.png", in: root, at: start)
            try write("app/a.pdf", in: root, at: start)
            let files = await GeneratedFileLocator().locate(search(root, changed: ["app/certa.png", "app/corrompida.png", "app/a.pdf"], since: nil))
            #expect(files.map(\.pixelSize) == [PixelSize(width: 1, height: 1), nil, nil])
        }
    }
}
