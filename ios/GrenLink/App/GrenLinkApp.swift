import SwiftUI

@main
struct GrenLinkApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .preferredColorScheme(model.colorScheme)
                .tint(GL.primary)
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab = 0

    var body: some View {
        TabView(selection: $tab) {
            ReceiveView()
                .tabItem { Label("Recevoir", systemImage: "arrow.down.circle") }
                .tag(0)
            SendView()
                .tabItem { Label("Envoyer", systemImage: "paperplane") }
                .tag(1)
            PCView()
                .tabItem { Label("PC", systemImage: "desktopcomputer") }
                .tag(2)
            SettingsView()
                .tabItem { Label("Réglages", systemImage: "gearshape") }
                .tag(3)
        }
        // Une seule feuille à la fois : la demande d'abord, puis la réception,
        // l'envoi, et enfin un message reçu.
        .sheet(isPresented: Binding(get: { model.incoming != nil }, set: { if !$0 { model.answer(false) } })) {
            if let request = model.incoming { IncomingSheet(request: request) }
        }
        .sheet(isPresented: Binding(get: { model.incoming == nil && model.inbound != nil }, set: { if !$0 { model.dismissInbound() } })) {
            InboundSheet()
        }
        .sheet(isPresented: Binding(get: { model.incoming == nil && model.inbound == nil && model.outgoing != nil }, set: { if !$0, model.incoming == nil, model.inbound == nil { model.closeOutgoing() } })) {
            OutgoingSheet()
        }
        .sheet(item: Binding(get: { model.incoming == nil && model.inbound == nil && model.outgoing == nil ? model.message : nil },
                             set: { model.message = $0 })) { item in
            MessageSheet(item: item)
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            // iOS coupe l'écoute en arrière-plan : on la rouvre au retour.
            if phase == .active { model.startServer() }
        }
    }
}
