import SwiftUI
import Domain

@main
struct MyWorkstationApp: App {
    @NSApplicationDelegateAdaptor private var quitGuard: QuitGuard
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup("My Workstation", id: "main") {
            RootView()
                .environment(model)
                .preferredColorScheme(.dark)
                .onAppear { quitGuard.model = model }
                .task { await model.start() }
        }
        .defaultSize(width: Size.windowDefaultWidth, height: Size.windowDefaultHeight)
        .windowStyle(.hiddenTitleBar)
        .commands { WorkstationCommands(model: model) }

        // Fase 6: sessão aberta numa janela própria.
        WindowGroup(model.text(UIText(.windowSession)), id: "session", for: SessionID.self) { $id in
            if let id {
                SessionWindowView(sessionID: id)
                    .environment(model)
                    .preferredColorScheme(.dark)
            }
        }
        .defaultSize(width: 640, height: 720)
    }
}
