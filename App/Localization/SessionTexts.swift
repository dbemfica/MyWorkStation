import Domain
import Application

extension AgentSession {
    /// Nome do projeto; a sessão solta mostra "Sem projeto" no idioma da interface.
    var projectText: UIText {
        projectID == nil && project == SessionsController.noProject ? UIText(.sessionNoProject) : .verbatim(project)
    }
}
