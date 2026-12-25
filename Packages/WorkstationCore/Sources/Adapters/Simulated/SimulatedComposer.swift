import Foundation
import Domain
import Application

/// Lista fixa para testes de interface: nenhuma pasta real é lida.
public struct SimulatedProjectFiles: ProjectFilesPort {
    public init() {}
    public func files(in directory: String) async throws -> [String] {
        ["LEIAME.md", "Fontes/Exemplo.swift", "Fontes/Outro exemplo.swift"]
    }
}

/// Shell simulado: responde a cada comando sem abrir processo. `espera` só termina quando interrompido.
public struct SimulatedShellCommand: ShellCommandPort {
    public init() {}
    public func start(_ command: String, directory: String, shell: String) async throws -> any ShellExecution {
        SimulatedShellExecution(command)
    }
}

final class SimulatedShellExecution: ShellExecution, @unchecked Sendable {
    let output: AsyncStream<String>
    private let continuation: AsyncStream<String>.Continuation

    init(_ command: String) {
        (output, continuation) = AsyncStream.makeStream(of: String.self)
        continuation.yield("saída simulada de \(command)\n")
        if command != "espera" { continuation.finish() }
    }

    var exitCode: Int32 { get async { 0 } }
    func terminate() async { continuation.finish() }
}
