import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Une photo ou une vidéo de la photothèque, copiée dans le dossier d'envoi.
struct PickedMedia: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { try copy($0.file) }
        FileRepresentation(importedContentType: .image) { try copy($0.file) }
        FileRepresentation(importedContentType: .item) { try copy($0.file) }
    }

    private static func copy(_ file: URL) throws -> PickedMedia {
        let destination = AppModel.newOutgoingFolder().appending(path: file.lastPathComponent)
        try FileManager.default.copyItem(at: file, to: destination)
        return PickedMedia(url: destination)
    }
}

struct SendView: View {
    @Environment(AppModel.self) private var model
    @State private var importing = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var loadingPhotos = false
    @State private var writing = false
    @State private var draft = ""
    @State private var addingManually = false
    @State private var manualAddress = ""
    @State private var manualError: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    selectionSection
                    devicesSection
                }
                .padding(.horizontal)
                .padding(.bottom, 24)
            }
            .refreshable { await model.scan() }
            .navigationTitle("Envoyer")
            .navigationBarTitleDisplayMode(.inline)
            .glBackground()
            .task { await model.scan() }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                if case let .success(urls) = result { model.addFiles(urls) }
            }
            .onChange(of: photoItems) { _, items in
                guard !items.isEmpty else { return }
                Task { await loadPhotos(items) }
            }
            .sheet(isPresented: $writing) { textComposer }
            .alert("Ajouter par adresse", isPresented: $addingManually) {
                TextField("192.168.1.20", text: $manualAddress)
                    .keyboardType(.numbersAndPunctuation)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Annuler", role: .cancel) {}
                Button("Ajouter") {
                    let address = manualAddress
                    Task { manualError = await model.addManually(address) }
                }
            } message: {
                Text("L'adresse IP de l'autre appareil, affichée dans son app.")
            }
            .alert("Appareil introuvable", isPresented: Binding(get: { manualError != nil }, set: { if !$0 { manualError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(manualError ?? "")
            }
        }
    }

    // MARK: Sélection

    private var selectionSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Sélection") {
                if !model.selection.isEmpty {
                    Button("Tout retirer") { withAnimation { model.clearSelection() } }
                        .font(.subheadline)
                }
            }
            HStack(spacing: 10) {
                Button { importing = true } label: { SelectionTile(symbol: "folder", title: "Fichiers") }
                    .buttonStyle(.plain)
                PhotosPicker(selection: $photoItems, matching: .any(of: [.images, .videos])) {
                    SelectionTile(symbol: "photo.on.rectangle", title: "Photos")
                }
                .buttonStyle(.plain)
                Button { draft = ""; writing = true } label: { SelectionTile(symbol: "text.bubble", title: "Texte") }
                    .buttonStyle(.plain)
                Button { paste() } label: { SelectionTile(symbol: "doc.on.clipboard", title: "Coller") }
                    .buttonStyle(.plain)
            }

            if loadingPhotos {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Préparation des photos…").font(.subheadline).foregroundStyle(.secondary)
                }
                .glCard(padding: 12)
            }

            if !model.selection.isEmpty {
                VStack(spacing: 0) {
                    ForEach(model.selection) { item in
                        HStack(spacing: 12) {
                            RoundIcon(symbol: item.symbol, size: 36)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.text ?? item.name)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Text(item.text != nil ? "Message" : item.size.taille)
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                            Button { withAnimation { model.remove(item) } } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.title3)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Retirer")
                        }
                        .padding(.vertical, 6)
                        if item.id != model.selection.last?.id { Divider().padding(.leading, 48) }
                    }
                    let total = model.selection.reduce(Int64(0)) { $0 + $1.size }
                    Text("\(model.selection.count) élément\(model.selection.count > 1 ? "s" : "") · \(total.taille)")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.top, 6)
                }
                .glCard(padding: 12)
            }
        }
    }

    private func paste() {
        let board = UIPasteboard.general
        if board.hasImages, let image = board.image, let data = image.pngData() {
            let file = AppModel.newOutgoingFolder().appending(path: "Image collée.png")
            if (try? data.write(to: file)) != nil { model.addFile(at: file) }
        } else if let text = board.string, !text.isEmpty {
            model.addText(text)
        } else if let url = board.url {
            model.addText(url.absoluteString)
        }
    }

    private func loadPhotos(_ items: [PhotosPickerItem]) async {
        loadingPhotos = true
        for item in items {
            if let media = try? await item.loadTransferable(type: PickedMedia.self) {
                model.addFile(at: media.url)
            }
        }
        photoItems = []
        loadingPhotos = false
    }

    private var textComposer: some View {
        NavigationStack {
            TextEditor(text: $draft)
                .padding(12)
                .navigationTitle("Message")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Annuler") { writing = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Ajouter") {
                            model.addText(draft)
                            writing = false
                        }
                        .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: Appareils

    private var devicesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Appareils à proximité") {
                HStack(spacing: 16) {
                    Button { Task { await model.scan() } } label: {
                        if model.scanning {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .disabled(model.scanning)
                    .accessibilityLabel("Chercher à nouveau")
                    Button { manualAddress = ""; addingManually = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("Ajouter par adresse IP")
                }
                .font(.body.weight(.semibold))
            }

            if model.peers.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Label(model.scanning ? "Recherche sur ton Wi-Fi…" : "Aucun appareil trouvé",
                          systemImage: model.scanning ? "wifi" : "wifi.exclamationmark")
                        .font(.body.weight(.semibold))
                    Text("Ouvre GrenLink sur l'autre appareil, ou l'envoi de fichiers de grenOS sur l'ordinateur, sur le même Wi-Fi.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .glCard()
            } else {
                ForEach(model.peers) { peer in
                    Button { model.send(to: peer) } label: { PeerRow(peer: peer, enabled: !model.selection.isEmpty) }
                        .buttonStyle(.plain)
                        .disabled(model.selection.isEmpty)
                }
                if model.selection.isEmpty {
                    Text("Choisis d'abord quoi envoyer, puis touche un appareil.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                }
            }
        }
    }
}
