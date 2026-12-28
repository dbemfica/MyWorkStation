import Foundation
import Observation
import Domain

/// Edição do lado direito do diff de um arquivo. Fica no controlador, então trocar de aba não perde o texto.
@MainActor
@Observable
final class GitDiffEditSession {
    enum Phase { case editing, saving, saved }

    /// Diff em que a edição começou. Vale até ela ser gravada ou descartada, mesmo que o arquivo mude fora do app.
    let document: GitDiffDocument
    /// Só o texto dos blocos que mudaram. Fora da observação, porque muda a cada tecla.
    @ObservationIgnored private(set) var texts: [Int: String] = [:]
    /// Muda só quando a edição começa ou volta ao original.
    private(set) var isDirty = false
    var phase = Phase.editing

    init(document: GitDiffDocument) { self.document = document }

    func edit(_ hunk: Int, text: String) {
        guard phase == .editing, document.hunks.indices.contains(hunk) else { return }
        // Os bytes contam: a igualdade do Swift aceita acentos escritos de formas diferentes.
        texts[hunk] = text.utf8.elementsEqual(document.hunks[hunk].source.newText.utf8) ? nil : text
        if isDirty == texts.isEmpty { isDirty = !texts.isEmpty }
    }
}
