import Foundation
import Testing
@testable import Domain

@Suite("Fase 5: anexos, pontos de restauração e diff por arquivo")
struct WorkspaceTests {
    // MARK: Anexos

    @Test func imageKindComesFromTheExtensionAndHeicNeedsConversion() {
        #expect(AttachmentPolicy.imageMediaType(forExtension: "PNG") == "image/png")
        #expect(AttachmentPolicy.imageMediaType(forExtension: "jpg") == "image/jpeg")
        #expect(AttachmentPolicy.imageMediaType(forExtension: "webp") == "image/webp")
        #expect(AttachmentPolicy.imageMediaType(forExtension: "heic") == "image/heic")
        #expect(AttachmentPolicy.imageMediaType(forExtension: "swift") == nil)
        #expect(AttachmentPolicy.needsConversion("image/heic"))
        #expect(AttachmentPolicy.needsConversion("image/heif"))
        #expect(!AttachmentPolicy.needsConversion("image/png"))
    }

    @Test func limitsRejectTooManyLargeOrUnsupportedAttachments() {
        let small = Attachment.image(path: "/tmp/a.png", name: "a.png", mediaType: "image/png", byteCount: 1000)
        #expect(AttachmentPolicy.rejection(adding: small, to: []) == nil)
        let full = Array(repeating: small, count: AttachmentPolicy.maxPerMessage)
        #expect(AttachmentPolicy.rejection(adding: small, to: full) == .tooMany)
        let big = Attachment.image(path: "/tmp/b.png", name: "b.png", mediaType: "image/png",
                                   byteCount: AttachmentPolicy.maxImageBytes + 1)
        #expect(AttachmentPolicy.rejection(adding: big, to: []) == .imageTooLarge)
        let heic = Attachment.image(path: "/tmp/c.heic", name: "c.heic", mediaType: "image/heic", byteCount: 10)
        #expect(AttachmentPolicy.rejection(adding: heic, to: []) == .unsupportedImage)
        let text = Attachment.pastedText(String(repeating: "x", count: AttachmentPolicy.maxTextBytes + 1))
        #expect(AttachmentPolicy.rejection(adding: text, to: []) == .textTooLarge)
        #expect(AttachmentRejection.tooMany.message.contains("\(AttachmentPolicy.maxPerMessage)"))
    }

    @Test func largePasteBecomesATextAttachment() {
        #expect(!AttachmentPolicy.shouldAttachPaste("uma linha curta"))
        #expect(AttachmentPolicy.shouldAttachPaste(String(repeating: "a", count: AttachmentPolicy.pasteCharacterThreshold + 1)))
        #expect(AttachmentPolicy.shouldAttachPaste(Array(repeating: "linha", count: AttachmentPolicy.pasteLineThreshold + 1).joined(separator: "\n")))
        let pasted = Attachment.pastedText("primeira linha\nsegunda")
        #expect(pasted.kind == .text)
        #expect(pasted.name == "Texto colado: primeira linha")
        #expect(pasted.byteCount == 22)
    }

    @Test func textAttachmentsAreRenderedIntoTheMessage() {
        let rendered = AttachmentPolicy.render([.pastedText("a\nb"), .image(path: "/x.png", name: "x.png", mediaType: "image/png", byteCount: 1)],
                                               into: "Olhe isto")
        #expect(rendered == "Olhe isto\n\nTexto colado pelo usuário (Texto colado: a):\n```\na\nb\n```")
    }

    @Test func oldMessagesDecodeWithoutAttachments() throws {
        let json = #"{"id":"6F2C2E8A-0000-4000-8000-000000000001","role":"user","text":"oi","createdAt":0,"state":"completed","contextSnapshot":[]}"#
        let message = try JSONDecoder().decode(Message.self, from: Data(json.utf8))
        #expect(message.attachmentList.isEmpty)
    }

    // MARK: Pontos de restauração

    @Test func checkpointsAreFoundByMessageAndForTheWholeSession() {
        var s = AgentSession(title: "t", project: "p", workingDirectory: "/repo",
                             selection: AgentSelection(providerID: ConnectorID("codex"), modelID: "m"))
        let first = UUID(), second = UUID()
        s.recordCheckpoint(FileCheckpoint(messageID: first, directory: "/repo", before: "c1"))
        s.recordCheckpoint(FileCheckpoint(messageID: second, directory: "/repo", before: "c2"))
        s.completeCheckpoint(messageID: first, after: "c1b")
        #expect(s.fileCheckpoint(for: first)?.after == "c1b")
        #expect(s.fileCheckpoint(for: second)?.after == nil)
        #expect(s.sessionBaseCheckpoint?.before == "c1")
        // Outra pasta (sessão movida para outro projeto) não conta como base da sessão atual.
        s.workingDirectory = "/outro"
        #expect(s.sessionBaseCheckpoint == nil)
    }

    @Test func checkpointListIsBoundedKeepingTheNewest() {
        var s = AgentSession(title: "t", project: "p", selection: AgentSelection(providerID: ConnectorID("codex"), modelID: "m"))
        for i in 0..<(AgentSession.checkpointLimit + 5) {
            s.recordCheckpoint(FileCheckpoint(messageID: UUID(), directory: "/r", before: "c\(i)"))
        }
        #expect(s.fileCheckpoints.count == AgentSession.checkpointLimit)
        #expect(s.fileCheckpoints.last?.before == "c\(AgentSession.checkpointLimit + 4)")
    }

    @Test func oldSessionsDecodeWithoutWorkspaceFields() throws {
        let s = AgentSession(title: "t", project: "p", selection: AgentSelection(providerID: ConnectorID("codex"), modelID: "m"))
        var object = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(s)) as? [String: Any])
        object["fileCheckpoints"] = nil
        object["worktree"] = nil
        object["linkedPullRequest"] = nil
        let decoded = try JSONDecoder().decode(AgentSession.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(decoded.fileCheckpoints.isEmpty)
        #expect(decoded.worktree == nil)
        #expect(decoded.linkedPullRequest == nil)
    }

    // MARK: Diff por arquivo

    @Test func patchIsSplitPerFileWithStatusAndCounts() {
        let patch = """
        diff --git a/App/main.swift b/App/main.swift
        index 111..222 100644
        --- a/App/main.swift
        +++ b/App/main.swift
        @@ -1,2 +1,2 @@
        -let a = 1
        +let a = 2
         print(a)
        diff --git a/novo arquivo.txt b/novo arquivo.txt
        new file mode 100644
        index 000..333
        --- /dev/null
        +++ b/novo arquivo.txt
        @@ -0,0 +1 @@
        +oi
        diff --git a/velho.txt b/velho.txt
        deleted file mode 100644
        --- a/velho.txt
        +++ /dev/null
        @@ -1 +0,0 @@
        -tchau
        diff --git a/antes.md b/depois.md
        similarity index 100%
        rename from antes.md
        rename to depois.md
        diff --git a/logo.png b/logo.png
        Binary files a/logo.png and b/logo.png differ
        """
        let files = PatchFile.split(patch)
        #expect(files.map(\.path) == ["App/main.swift", "novo arquivo.txt", "velho.txt", "depois.md", "logo.png"])
        #expect(files.map(\.status) == [.modified, .added, .deleted, .renamed, .modified])
        #expect(files[3].oldPath == "antes.md")
        #expect(files[0].additions == 1 && files[0].deletions == 1)
        #expect(files[1].additions == 1 && files[2].deletions == 1)
        #expect(files[4].isBinary)
        #expect(files[0].patch.hasPrefix("diff --git a/App/main.swift"))
        #expect(!files[0].patch.contains("novo arquivo"))
        #expect(PatchFile.split("").isEmpty)
    }

    @Test func lineCommentBecomesAQuoteWithFileAndLine() {
        let item = ContextItem.lineComment(path: "App/main.swift", line: 12, code: "let a = 2", comment: "Use uma constante")
        #expect(item.kind == .quote)
        #expect(item.title == "Citação: App/main.swift:12")
        #expect(item.scope == "App/main.swift:12\nlet a = 2")
        #expect(item.comment == "Use uma constante")
    }
}
