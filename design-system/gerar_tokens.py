#!/usr/bin/env python3
"""Exporta os tokens de My Workstation para CSS e SwiftUI."""

import argparse
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent
WEIGHTS = {400: "regular", 500: "medium", 600: "semibold", 700: "bold"}
CONTRAST = {
    4.5: [
        ("text", "canvas"),
        ("text", "surface"),
        ("text-secondary", "surface"),
        ("text-secondary", "selection"),
        ("text-secondary", "neutral-surface"),
        ("accent", "canvas"),
        ("on-accent", "accent"),
        ("on-recording", "recording"),
        ("success", "success-surface"),
        ("warning", "warning-surface"),
        ("error", "error-surface"),
        ("source-teams", "surface"),
        ("info", "sidebar"),
        ("info", "selection"),
        ("input", "sidebar"),
        ("input", "selection"),
        ("text", "user-bubble"),
        ("text-emphasis", "user-bubble"),
        ("text-secondary", "canvas"),
        ("text-secondary", "user-bubble"),
        ("text-secondary", "hover"),
        ("text-tertiary", "canvas"),
        ("approval", "approval-surface"),
        ("text", "approval-surface"),
        ("paused", "surface"),
        ("link", "canvas"),
        ("link", "user-bubble"),
        ("code-text", "code-background"),
        ("syntax-keyword", "surface"),
        ("syntax-string", "surface"),
        ("syntax-number", "surface"),
        ("syntax-comment", "surface"),
        ("syntax-type", "surface"),
        ("syntax-property", "surface"),
    ],
    3: [
        ("focus", "surface"),
        ("focus", "selection"),
        ("border", "canvas"),
        ("border", "surface"),
    ],
}
# A bolinha do projeto aparece no card, em qualquer estado dele, e nas folhas.
PROJECT_COLOR_BACKGROUNDS = ("sidebar", "selection", "hover", "overlay")


def swift_name(name):
    head, *parts = name.split("-")
    return head + "".join(part.capitalize() for part in parts)


def rgb(hex_value):
    if not re.fullmatch(r"#[0-9A-Fa-f]{6}", hex_value):
        raise ValueError(f"Cor sRGB inválida: {hex_value}")
    return [int(hex_value[offset : offset + 2], 16) / 255 for offset in (1, 3, 5)]


def luminance(color):
    channels = [
        channel / 12.92 if channel <= 0.04045 else ((channel + 0.055) / 1.055) ** 2.4
        for channel in rgb(color)
    ]
    return sum(channel * weight for channel, weight in zip(channels, (0.2126, 0.7152, 0.0722)))


def contrast_ratio(first, second):
    low, high = sorted([luminance(first), luminance(second)])
    return (high + 0.05) / (low + 0.05)


def validate(tokens):
    if tokens["colorSpace"] != "sRGB" or tokens["theme"] != "dark":
        raise ValueError("Esta versão define a paleta escura em sRGB.")

    colors = tokens["color"]
    for color in colors.values():
        rgb(color)

    for threshold, pairs in CONTRAST.items():
        for foreground, background in pairs:
            ratio = contrast_ratio(colors[foreground], colors[background])
            if ratio < threshold:
                raise ValueError(f"Contraste {foreground}/{background}: {ratio:.3f} < {threshold}")

    for name in (name for name in colors if name.startswith("project-")):
        for background in PROJECT_COLOR_BACKGROUNDS:
            ratio = contrast_ratio(colors[name], colors[background])
            if ratio < 3:
                raise ValueError(f"Contraste {name}/{background}: {ratio:.3f} < 3")

    for name, style in tokens["typography"].items():
        if style["size"] <= 0 or style["lineHeight"] < style["size"] or style["weight"] not in WEIGHTS:
            raise ValueError(f"Papel tipográfico inválido: {name}")

    for group in ("dimension", "motionMs"):
        if any(type(value) is not int or value < 0 for value in tokens[group].values()):
            raise ValueError(f"As medidas de {group} precisam ser inteiros não negativos.")

    size = tokens["dimension"]
    if not size["session-sidebar-min-width"] <= size["session-sidebar-width"] <= size["session-sidebar-max-width"]:
        raise ValueError("Largura inicial do painel fora do intervalo.")
    minimum = size["rail-width"] + size["session-sidebar-min-width"] + size["workspace-min-width"]
    if size["window-min-width"] < minimum:
        raise ValueError("A janela mínima não acomoda as três regiões.")


def css(tokens):
    lines = [
        "/* Gerado de tokens.json com gerar_tokens.py. Não edite diretamente. */",
        ":root {",
        '  --mws-font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif;',
    ]
    lines += [f"  --mws-color-{key}: {value};" for key, value in tokens["color"].items()]
    lines += [""] + [f"  --mws-size-{key}: {value}px;" for key, value in tokens["dimension"].items()]
    lines.append("")
    for name, style in tokens["typography"].items():
        lines += [
            f"  --mws-font-{name}-size: {style['size']}px;",
            f"  --mws-font-{name}-line-height: {style['lineHeight']}px;",
            f"  --mws-font-{name}-weight: {style['weight']};",
        ]
    lines += [""] + [f"  --mws-motion-{key}: {value}ms;" for key, value in tokens["motionMs"].items()]
    return "\n".join([*lines, "}", ""])


def swift(tokens):
    lines = [
        "// Gerado de tokens.json com gerar_tokens.py. Não edite diretamente.",
        "import SwiftUI",
        "",
        "enum WorkstationTokens {",
        "    enum Palette {",
    ]
    lines += [
        f"        static let {swift_name(name)} = color(0x{value[1:].upper()})"
        for name, value in tokens["color"].items()
    ]
    lines += [
        "",
        "        private static func color(_ rgb: UInt32) -> Color {",
        "            Color(",
        "                .sRGB,",
        "                red: Double((rgb >> 16) & 0xFF) / 255,",
        "                green: Double((rgb >> 8) & 0xFF) / 255,",
        "                blue: Double(rgb & 0xFF) / 255",
        "            )",
        "        }",
        "    }",
        "",
        "    enum Size {",
    ]
    lines += [f"        static let {swift_name(name)}: CGFloat = {value}" for name, value in tokens["dimension"].items()]
    lines += [
        "    }",
        "",
        "    struct TypeStyle {",
        "        let size: CGFloat",
        "        let lineHeight: CGFloat",
        "        let weight: Font.Weight",
        "        /// Altura de linha aplicada como total exato, e não como espaço somado entre linhas.",
        "        var isExact = false",
        "",
        "        var font: Font { .system(size: size, weight: weight) }",
        "    }",
        "",
        "    enum Typography {",
    ]
    for name, style in tokens["typography"].items():
        size, height, weight = style["size"], style["lineHeight"], WEIGHTS[style["weight"]]
        exact = ", isExact: true" if style.get("exact") else ""
        lines.append(f"        static let {swift_name(name)} = TypeStyle(size: {size}, lineHeight: {height}, weight: .{weight}{exact})")
    lines += ["    }", "", "    enum Motion {"]
    lines += [f"        static let {swift_name(name)}: Double = {value} / 1_000" for name, value in tokens["motionMs"].items()]
    return "\n".join([*lines, "    }", "}", ""])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="Valida os tokens e compara as exportações.")
    args = parser.parse_args()
    with (ROOT / "tokens.json").open(encoding="utf-8") as source:
        tokens = json.load(source)
    validate(tokens)

    generated = ROOT / "generated"
    exports = {"tokens.css": css(tokens), "WorkstationTokens.swift": swift(tokens)}
    if args.check:
        for name, expected in exports.items():
            path = generated / name
            if not path.is_file() or path.read_text(encoding="utf-8") != expected:
                raise SystemExit(f"Exportação desatualizada: generated/{name}. Rode python3 gerar_tokens.py.")
        print("Tokens, contraste e exportações conferidos.")
        return

    generated.mkdir(exist_ok=True)
    for name, output in exports.items():
        (generated / name).write_text(output, encoding="utf-8")
    print("Exportações geradas em generated/.")


if __name__ == "__main__":
    main()
