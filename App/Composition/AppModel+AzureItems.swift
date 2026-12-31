import Foundation
import Observation
import Domain
import Application
import Adapters

/// Item aberto nos detalhes do Azure Boards, com o estado que a pessoa escolheu e ainda não salvou.
@MainActor
@Observable
final class OpenWorkItem: Identifiable {
    private(set) var item: WorkItem
    /// Estados do processo do projeto, sempre com o atual.
    private(set) var states: [String]
    private(set) var detail: WorkItemDetail?
    var state: String
    fileprivate(set) var error: AppText?
    fileprivate(set) var isLoading = false

    var hasChange: Bool { state != item.state }

    init(item: WorkItem, states: [String]) {
        self.item = item
        self.states = states.contains(item.state) ? states : [item.state] + states
        state = item.state
    }

    fileprivate func show(_ detail: WorkItemDetail) {
        // Só acompanha o estado lido agora se a pessoa ainda não escolheu outro.
        if !hasChange { state = detail.item.state }
        item = detail.item
        self.detail = detail
        if !states.contains(item.state) { states.insert(item.state, at: 0) }
    }
}

extension AppModel {
    func loadDetail(of open: OpenWorkItem, on connector: ConnectorID) async {
        guard let port = composition.port(connector, (any WorkItemDetailPort).self) else { return }
        open.isLoading = true
        defer { open.isLoading = false }
        do {
            let detail = try await port.detail(of: open.item)
            guard !Task.isCancelled else { return }
            open.show(detail)
            open.error = nil
        } catch {
            guard !Task.isCancelled else { return }
            open.error = WorkErrorText.describe(error)
        }
    }

    /// Fecha os detalhes e pede a confirmação da mudança de estado.
    func saveOpenWorkItem(on connector: ConnectorID) {
        guard let open = openWorkItem, open.hasChange else { return }
        openWorkItem = nil
        requestChange(of: open.item, .setState(open.state), title: AppText("app.changeNumberFromStateToState2", "Mudar #\(open.item.number) de \(open.item.state) para \(open.state)", "\(open.item.number)", open.item.state, open.state), on: connector)
    }
}
