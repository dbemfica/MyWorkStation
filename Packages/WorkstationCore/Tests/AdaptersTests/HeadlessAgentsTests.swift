import Testing
import Domain
import Application
import Adapters

@Suite struct HeadlessAgentsTests {
    @Test func googleOpensOfficialLoginWhenSignedOut() async {
        let runner = StubRunner(expected: ["login", "--status"], result: .init(exitCode: 1, stdout: "", stderr: ""))
        let connector = HeadlessAgentConnector(.antigravity, locator: locator("agy"), runner: runner) { arguments in
            #expect(arguments == ["/mock/agy", "login"])
        }
        #expect(await connector.connect() == .loginRequired)
    }

    private func locator(_ name: String) -> ExecutableLocator {
        ExecutableLocator(isExecutable: { $0 == "/mock/" + name }, loginShellPath: { nil },
                          processPath: "/mock", home: "/mock")
    }

    private struct StubRunner: CommandRunning {
        let expected: [String]
        let result: CommandResult

        func run(_ executable: String, _ arguments: [String], workingDirectory: String?, timeout: Double) async throws -> CommandResult {
            #expect(arguments == expected)
            #expect(executable.hasPrefix("/mock/"))
            if expected.contains("--format") || expected.contains("--output-format") {
                #expect(workingDirectory == "/synthetic")
            }
            return result
        }
    }
}
