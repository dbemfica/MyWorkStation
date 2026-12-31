import AppKit
import Observation
import Domain
import Application

/// Espelho da tela de um dispositivo. O quadro pertence sempre ao dispositivo mostrado.
@MainActor
@Observable
final class DeviceMirror {
    private(set) var frame: NSImage?
    var error: AppText?
    @ObservationIgnored private var deviceID: String?

    /// Passa a mostrar outro dispositivo e solta o quadro do anterior.
    func show(_ device: DeviceTarget?) {
        guard deviceID != device?.id else { return }
        deviceID = device?.id
        frame = nil
        error = nil
    }

    /// Captura em intervalos até a tarefa ser cancelada, só com o app à vista. O que chega depois do cancelamento é descartado.
    func run(_ device: DeviceTarget, interval: Duration = .seconds(2), isVisible: () -> Bool = { true },
             screenshot: (DeviceTarget) async throws -> Data) async {
        show(device)
        while !Task.isCancelled {
            guard isVisible() else {
                try? await Task.sleep(for: interval)
                continue
            }
            do {
                let data = try await screenshot(device)
                guard !Task.isCancelled, deviceID == device.id else { return }
                frame = NSImage(data: data)
                error = nil
            } catch {
                guard !Task.isCancelled, deviceID == device.id else { return }
                self.error = WorkspaceErrorText.describe(error)
            }
            try? await Task.sleep(for: interval)
        }
    }
}
