import Foundation
import ScreenCaptureKit
import ApplicationServices
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import Domain
import Application

/// Captura de janelas com ScreenCaptureKit e texto pela API de acessibilidade.
/// O macOS pede a permissão de gravação de tela na primeira captura, por ação do usuário.
public struct ScreenWindowCapture: WindowCapturePort {
    public init() {}

    public func windows() async throws -> [CapturableWindow] {
        let content = try await shareableContent()
        let own = ProcessInfo.processInfo.processIdentifier
        return content.windows.compactMap { window in
            guard let app = window.owningApplication, app.processID != own, window.windowLayer == 0,
                  window.frame.width > 40, window.frame.height > 40 else { return nil }
            return CapturableWindow(id: window.windowID, appName: app.applicationName, title: window.title ?? "")
        }
    }

    public func capture(_ target: CapturableWindow) async throws -> WindowCapture {
        let content = try await shareableContent()
        guard let window = content.windows.first(where: { $0.windowID == target.id }) else {
            throw NormalizedError(code: "window-gone", message: AppText("adapters.theDisplayNameWindowIsNoLonger", "A janela \(target.displayName) não está mais aberta.", target.displayName))
        }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let config = SCStreamConfiguration()
        let scale = Int(filter.pointPixelScale)
        config.width = Int(window.frame.width) * max(scale, 1)
        config.height = Int(window.frame.height) * max(scale, 1)
        config.showsCursor = false
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        let text = window.owningApplication.map { Self.accessibilityText(pid: $0.processID, title: target.title) } ?? ""
        return WindowCapture(png: try Self.png(image), window: target, accessibilityText: text)
    }

    private func shareableContent() async throws -> SCShareableContent {
        do {
            return try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        } catch {
            throw NormalizedError(code: "screen-recording", message: AppText("adapters.theAppDoesntHavePermissionTo", "O app não tem permissão para gravar a tela."),
                                  recovery: AppText("adapters.allowItInSystemSettingsPrivacy", "Permita em Ajustes do Sistema → Privacidade e Segurança → Gravação de Tela e Áudio do Sistema."))
        }
    }

    static func png(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            throw NormalizedError(code: "png", message: AppText("adapters.couldntSaveTheCapture", "Não foi possível gravar a captura."))
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw NormalizedError(code: "png", message: AppText("adapters.couldntSaveTheCapture", "Não foi possível gravar a captura.")) }
        return data as Data
    }

    /// Texto visível da janela (títulos, valores e descrições), limitado. Vazio sem permissão de acessibilidade.
    static func accessibilityText(pid: pid_t, title: String, limit: Int = 8000) -> String {
        guard AXIsProcessTrusted() else { return "" }
        let app = AXUIElementCreateApplication(pid)
        var windowsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &windowsRef) == .success,
              let windows = windowsRef as? [AXUIElement] else { return "" }
        let window = windows.first { (string($0, kAXTitleAttribute) ?? "") == title } ?? windows.first
        guard let window else { return "" }
        var lines: [String] = []
        var total = 0
        var visited = 0
        func walk(_ element: AXUIElement, depth: Int) {
            guard depth < 40, visited < 4000, total < limit else { return }
            visited += 1
            for attribute in [kAXTitleAttribute, kAXValueAttribute, kAXDescriptionAttribute] {
                if let text = string(element, attribute)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
                   lines.last != text {
                    lines.append(text)
                    total += text.count
                }
            }
            var childrenRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &childrenRef) == .success,
               let children = childrenRef as? [AXUIElement] {
                children.forEach { walk($0, depth: depth + 1) }
            }
        }
        walk(window, depth: 0)
        let joined = lines.joined(separator: "\n")
        return joined.count > limit ? String(joined.prefix(limit)) + "\n[texto cortado]" : joined
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }
}
