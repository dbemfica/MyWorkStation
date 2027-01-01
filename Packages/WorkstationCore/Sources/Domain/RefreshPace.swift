/// Intervalos da interface para cada estado da janela. `nil` suspende: nenhuma tarefa acorda.
public struct RefreshPace: Hashable, Sendable {
    // Dados compartilhados: valem pela janela mais ativa.
    /// Texto, saída de ações e uso de uma sessão de agente.
    public let stream: Duration?
    /// Saída de um comando do usuário.
    public let command: Duration?
    public let terminal: Duration?

    // Apresentação: valem pela própria janela.
    /// Entre blocos prontos da resposta.
    public let reveal: Duration?
    /// Silêncio que libera o trecho incompleto.
    public let revealIdle: Duration?
    /// Tempo decorrido no card da sessão e no turno.
    public let elapsed: Duration?
    public let dictation: Duration?
    public let dashboardAge: Duration?
    /// Efeitos e indicadores animados.
    public let animates: Bool

    // Serviços: valem pelas janelas que os usam.
    public let git: Duration?
    public let dashboard: Duration?
    public let mirror: Duration?

    public init(_ activity: WindowActivity) {
        switch activity {
        case .focused:
            self.init(stream: .milliseconds(33), command: .milliseconds(50), terminal: .milliseconds(50),
                      reveal: .milliseconds(400), revealIdle: .milliseconds(800), elapsed: .seconds(1), onScreen: true,
                      animates: true, git: .seconds(3), mirror: .seconds(2))
        case .visible:
            self.init(stream: .milliseconds(250), command: .milliseconds(250), terminal: .milliseconds(250),
                      reveal: .milliseconds(800), revealIdle: .milliseconds(1600), elapsed: .seconds(5), onScreen: true,
                      animates: false, git: .seconds(15), mirror: .seconds(5))
        case .covered:
            self.init(stream: .seconds(1), command: .seconds(1), terminal: .seconds(1))
        case .hidden:
            self.init()
        }
    }

    private init(stream: Duration? = nil, command: Duration? = nil, terminal: Duration? = nil, reveal: Duration? = nil,
                 revealIdle: Duration? = nil, elapsed: Duration? = nil, onScreen: Bool = false, animates: Bool = false,
                 git: Duration? = nil, mirror: Duration? = nil) {
        self.stream = stream
        self.command = command
        self.terminal = terminal
        self.reveal = reveal
        self.revealIdle = revealIdle
        self.elapsed = elapsed
        self.dictation = onScreen ? .seconds(1) : nil
        self.dashboardAge = onScreen ? .seconds(60) : nil
        self.animates = animates
        self.git = git
        self.dashboard = onScreen ? .seconds(60) : nil
        self.mirror = mirror
    }
}
