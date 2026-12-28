import SwiftUI

/// Atalhos da tela do Git.
struct GitShortcutsView: View {
    @Environment(\.dismiss) private var dismiss

    private static let shortcuts: [(String, [String])] = [
        ("Fazer commit da mensagem atual", ["⌘", "↵"]),
        ("Trocar ou criar branch", ["⌘", "⇧", "B"]),
        ("Mostrar ou recolher a barra do Git", ["⌘", "B"]),
        ("Salvar a edição do diff", ["⌘", "S"]),
        ("Próximo bloco do diff", ["J"]),
        ("Bloco anterior do diff", ["K"]),
        ("Alternar entre lado a lado e em linha", ["V"]),
        ("Mostrar ou esconder a autoria", ["B"]),
        ("Abrir esta lista", ["?"]),
        ("Fechar janela ou menu", ["Esc"]),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                SectionTitle(text: "Atalhos do Git")
                Spacer()
                IconButton(symbol: "xmark", label: "Fechar", size: Size.scmRowHeight, iconSize: 14) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(Size.space4)
            Divider().overlay(Palette.separator)
            VStack(spacing: Size.space2) {
                ForEach(Self.shortcuts, id: \.0) { title, keys in
                    HStack(spacing: Size.space1) {
                        Text(title).type(Typo.body).foregroundStyle(Palette.text)
                        Spacer(minLength: Size.space3)
                        ForEach(keys, id: \.self) { key in
                            Text(key).font(.system(size: 11, weight: .medium, design: .monospaced)).foregroundStyle(Palette.text)
                                .padding(.horizontal, 6).frame(minWidth: 22, minHeight: 22)
                                .background(RoundedRectangle(cornerRadius: 5).fill(Palette.canvas))
                                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Palette.componentBorder))
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
                Text("As letras soltas valem com o foco no diff ou na área do commit, nunca enquanto você digita.")
                    .type(Typo.caption).foregroundStyle(Palette.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, Size.space2)
            }
            .padding(Size.space4)
        }
        .frame(width: 440)
        .background(Palette.surface)
    }
}
