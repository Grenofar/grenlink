import QuickLook
import SwiftUI
import UIKit

struct ReceiveView: View {
    @Environment(AppModel.self) private var model
    @State private var preview: URL?
    @State private var confirmClear = false

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    RadarView(active: model.serverError == nil)
                        .padding(.top, 8)

                    VStack(spacing: 6) {
                        Text(model.alias)
                            .font(.title.bold())
                            .multilineTextAlignment(.center)
                        Text(status)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }

                    if let error = model.serverError {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline)
                            .foregroundStyle(GL.danger)
                            .glCard()
                    }

                    Toggle(isOn: $model.autoAccept) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Accepter sans demander").font(.body.weight(.semibold))
                            Text("Les fichiers arrivent directement dans « Reçus ».")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .glCard()

                    VStack(alignment: .leading, spacing: 10) {
                        SectionHeader(title: "Reçus récemment") {
                            if !model.received.isEmpty {
                                Button("Effacer") { confirmClear = true }
                                    .font(.subheadline)
                            }
                        }
                        if model.received.isEmpty {
                            Text("Rien pour l'instant. Garde GrenLink ouvert : les autres appareils de ton Wi-Fi te voient et peuvent t'envoyer des fichiers.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .glCard()
                        } else {
                            VStack(spacing: 0) {
                                ForEach(model.received) { item in
                                    Button { open(item) } label: { ReceivedRow(item: item) }
                                        .buttonStyle(.plain)
                                        .contextMenu { menu(for: item) }
                                    if item.id != model.received.last?.id { Divider().padding(.leading, 54) }
                                }
                            }
                            .glCard(padding: 12)
                        }
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 24)
            }
            .navigationTitle("Recevoir")
            .navigationBarTitleDisplayMode(.inline)
            .glBackground()
            .quickLookPreview($preview)
            .confirmationDialog("Effacer l'historique ?", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Effacer l'historique", role: .destructive) { model.clearHistory() }
            } message: {
                Text("Les fichiers restent dans le dossier « Reçus » de l'app Fichiers.")
            }
        }
    }

    private var status: String {
        if model.serverError != nil { return "Réception indisponible" }
        if let ip = model.address { return "Prêt à recevoir · \(ip)" }
        return "Prêt à recevoir · connecte-toi au Wi-Fi"
    }

    private func open(_ item: ReceivedItem) {
        if item.text != nil {
            model.message = item
        } else if let url = item.url, FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            preview = url
        }
    }

    @ViewBuilder
    private func menu(for item: ReceivedItem) -> some View {
        if let text = item.text {
            Button { UIPasteboard.general.string = text } label: { Label("Copier", systemImage: "doc.on.doc") }
            ShareLink(item: text) { Label("Partager", systemImage: "square.and.arrow.up") }
        } else if let url = item.url {
            ShareLink(item: url) { Label("Partager ou enregistrer", systemImage: "square.and.arrow.up") }
        }
        Button(role: .destructive) { model.delete(item) } label: { Label("Supprimer", systemImage: "trash") }
    }
}
