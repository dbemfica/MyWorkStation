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
    private(set) var deviceID: String?
    /// Captura enquanto uma janela à vista mostra o dispositivo.
    @ObservationIgnored private(set) var round: PeriodicRound?

    init() {}

    init(_ device: DeviceTarget, scheduler: any PaceScheduler, screenshot: @escaping @MainActor (DeviceTarget) async throws -> Data) {
        deviceID = device.id
        round = makeRound(device, scheduler: scheduler, pace: { RefreshPace($0).mirror }, screenshot: screenshot)
    }

    /// Passa a mostrar outro dispositivo e solta o quadro do anterior.
    func show(_ device: DeviceTarget?) {
        guard deviceID != device?.id else { return }
        deviceID = device?.id
        frame = nil
        error = nil
    }

    /// Captura em intervalos até a tarefa ser cancelada, como numa janela sempre em foco.
    func run(_ device: DeviceTarget, interval: Duration = .seconds(2),
             screenshot: @escaping @MainActor (DeviceTarget) async throws -> Data) async {
        show(device)
        let round = makeRound(device, scheduler: SystemPaceScheduler.shared, pace: { _ in interval }, screenshot: screenshot)
        round.use(by: 0, .focused)
        // Termina só com o cancelamento.
        for await _ in AsyncStream<Never>.makeStream().stream {}
        round.release(0)
    }

    private func makeRound(_ device: DeviceTarget, scheduler: any PaceScheduler, pace: @escaping @MainActor (WindowActivity) -> Duration?,
                           screenshot: @escaping @MainActor (DeviceTarget) async throws -> Data) -> PeriodicRound {
        PeriodicRound(scheduler: scheduler, resume: .whenDue, cancelsWork: true, pace: pace,
                      hasResult: { [weak self] in self?.frame != nil }) { [weak self] in
            let result: Result<Data, any Error>
            do { result = .success(try await screenshot(device)) } catch { result = .failure(error) }
            // O que chega depois de cobrir a janela, fechar ou trocar de dispositivo é descartado.
            guard !Task.isCancelled, let self, deviceID == device.id else { return }
            switch result {
            case .success(let data):
                frame = NSImage(data: data)
                if error != nil { error = nil }
            case .failure(let failure): error = WorkspaceErrorText.describe(failure)
            }
        }
    }
}

/// Um espelho por dispositivo: painéis de janelas diferentes dividem a mesma captura. Quem segura o espelho é a tela.
@MainActor
final class DeviceMirrorStore {
    private struct Weak { weak var mirror: DeviceMirror? }

    private let scheduler: any PaceScheduler
    private let screenshot: @MainActor (DeviceTarget) async throws -> Data
    private var mirrors: [String: Weak] = [:]

    init(scheduler: any PaceScheduler = SystemPaceScheduler.shared, screenshot: @escaping @MainActor (DeviceTarget) async throws -> Data) {
        self.scheduler = scheduler
        self.screenshot = screenshot
    }

    func mirror(for device: DeviceTarget) -> DeviceMirror {
        if let mirror = mirrors[device.id]?.mirror { return mirror }
        mirrors = mirrors.filter { $0.value.mirror != nil }
        let mirror = DeviceMirror(device, scheduler: scheduler, screenshot: screenshot)
        mirrors[device.id] = Weak(mirror: mirror)
        return mirror
    }
}
