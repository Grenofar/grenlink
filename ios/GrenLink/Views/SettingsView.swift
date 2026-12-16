import SwiftUI
import UIKit

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State private var name = ""

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                Section {
                    TextField("Nom de l'appareil", text: $name)
                        .submitLabel(.done)
                        .onSubmit(saveName)
                    Button("Nouveau nom au hasard") {
                        model.alias = AppModel.randomAlias()
                        name = model.alias
                    }
                } header: {
                    Text("Cet appareil")
                } footer: {
                    Text("C'est ce nom que voient les autres appareils.")
                }

                Section("Réception") {
                    Toggle("Accepter sans demander", isOn: $model.autoAccept)
                    Button {
                        openReceivedFolder()
                    } label: {
                        Label("Ouvrir « Reçus » dans Fichiers", systemImage: "folder")
                    }
                }

                Section("Apparence") {
                    Picker("Thème", selection: $model.appearance) {
                        Text("Auto").tag("system")
                        Text("Clair").tag("light")
                        Text("Sombre").tag("dark")
                    }
                    .pickerStyle(.segmented)
                }

                Section {
                    LabeledContent("Version", value: version)
                    if let ip = model.address {
                        LabeledContent("Adresse sur le Wi-Fi", value: ip)
                    }
                    LabeledContent("Port", value: String(Wire.port))
                } header: {
                    Text("À propos")
                } footer: {
                    Text("GrenLink envoie et reçoit des fichiers directement entre les appareils de ton Wi-Fi : rien ne passe par Internet, aucun compte, aucune donnée collectée. Il fonctionne avec grenOS et avec les applications qui suivent le protocole ouvert LocalSend v2.")
                }
            }
            .navigationTitle("Réglages")
            .navigationBarTitleDisplayMode(.inline)
            .glBackground()
            .onAppear { name = model.alias }
            .onDisappear(perform: saveName)
        }
    }

    private var version: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(v) (\(b))"
    }

    private func saveName() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            name = model.alias
        } else {
            model.alias = String(trimmed.prefix(40))
        }
    }

    /// L'app Fichiers, ouverte sur notre dossier « Reçus ».
    private func openReceivedFolder() {
        let path = AppModel.receivedFolder.path(percentEncoded: false)
        var components = URLComponents()
        components.scheme = "shareddocuments"
        components.path = path
        if let url = components.url { openURL(url) }
    }
}
