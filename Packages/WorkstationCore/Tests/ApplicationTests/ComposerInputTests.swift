import Testing
@testable import Application

@Suite("Teclas do compositor")
struct ComposerInputTests {
    @Test func enterSends() {
        #expect(ComposerInput.resolveReturn(hasMarkedText: false, canSend: true) == .send)
    }
    @Test func shiftEnterInsertsNewline() {
        #expect(ComposerInput.resolveReturn(shift: true, hasMarkedText: false, canSend: true) == .insertNewline)
    }
    @Test func commandEnterSends() {
        #expect(ComposerInput.resolveReturn(command: true, hasMarkedText: false, canSend: true) == .send)
    }
    @Test func imeCompositionBlocksSend() {
        #expect(ComposerInput.resolveReturn(command: true, hasMarkedText: true, canSend: true) == .passThrough)
        #expect(ComposerInput.resolveReturn(hasMarkedText: true, canSend: true) == .passThrough)
    }
    @Test func enterWhenCannotSendDoesNothing() {
        #expect(ComposerInput.resolveReturn(command: true, hasMarkedText: false, canSend: false) == .ignore)
        #expect(ComposerInput.resolveReturn(hasMarkedText: false, canSend: false) == .ignore)
    }
}
