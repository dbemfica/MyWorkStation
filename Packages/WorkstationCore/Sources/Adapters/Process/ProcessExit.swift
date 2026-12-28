import Dispatch
import Foundation

/// Avisa quando um processo termina, mesmo que não seja filho do app. O sistema avisa: não há consulta periódica.
enum ProcessExit {
    typealias Cancel = @Sendable () -> Void
    typealias Watcher = @Sendable (_ pid: Int32, _ handler: @escaping @Sendable () -> Void) -> Cancel

    static let watch: Watcher = { pid, handler in
        let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .global())
        source.setEventHandler {
            handler()
            source.cancel()
        }
        source.resume()
        // Encerrado antes da observação: o sistema pode não avisar.
        if kill(pid, 0) != 0, errno == ESRCH { handler() }
        return { source.cancel() }
    }
}
