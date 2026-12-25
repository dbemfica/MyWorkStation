public enum GitRemoteAction: Sendable {
    case add(name: String, url: String)
    case setURL(name: String, url: String)
    case fetch(String)
    /// Busca no remoto da branch atual, como `git fetch` sem argumentos.
    case fetchDefault
    case pull
    case push
    case publish(remote: String, branch: String)
    case forcePush(remote: String, branch: String, expected: String)
}
