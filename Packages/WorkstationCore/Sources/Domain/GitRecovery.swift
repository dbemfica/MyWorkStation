public enum GitRecovery: Sendable {
    case amend(String)
    case amendKeepingMessage
    case undoLocalCommit
    case revert(GitCommit)
    case discard(GitChange)
    case discardAll([GitChange])
}
