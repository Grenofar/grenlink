import SwiftUI
import UIKit

/// « Loutre Calme veut t'envoyer 3 fichiers » : accepter ou refuser.
struct IncomingSheet: View {
    @Environment(AppModel.self) private var model
    let request: IncomingRequest

    var body: some View {
        VStack(spacing: 18) {
            RoundIcon(symbol: Peer(info: request.sender, host: "", port: 0, scheme: "").symbol, size: 72)
                .padding(.top, 28)
            VStack(spacing: 4) {
                Text(request.sender.alias).font(.title2.bold())
                Text("veut t'envoyer \(request.files.count) fichier\(request.files.count > 1 ? "s" : "") · \(request.totalSize.taille)")
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)

            ScrollView {
                VStack(spacing: 0) {
                    ForEach(request.files, id: \.id) { file in
                        HStack(spacing: 12) {
                            RoundIcon(symbol: UTTypeLookup.symbol(forFileName: file.fileName), size: 34)
                            Text(file.fileName).font(.subheadline).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 0)
                            Text(file.size.taille).font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 6)
                    }
                }
                .glCard(padding: 12)
            }
            .frame(maxHeight: 260)

            HStack(spacing: 12) {
                Button("Refuser") { model.answer(false) }
                    .buttonStyle(SecondaryButtonStyle())
                Button("Accepter") { model.answer(true) }
                    .buttonStyle(PrimaryButtonStyle())
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 20)
        .presentationDetents([.medium, .large])
    }
}

/// La réception en cours, puis « Reçu ».
struct InboundSheet: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 20) {
            if let p = model.inbound {
                TransferRing(fraction: p.fraction, finished: p.finished, failed: p.failure != nil)
                    .padding(.top, 32)
                VStack(spacing: 4) {
                    Text(title(p)).font(.title3.bold())
                    Text(detail(p)).foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center)
                Spacer(minLength: 0)
                Button(p.finished || p.failure != nil ? "Terminé" : "Annuler") { model.dismissInbound() }
                    .buttonStyle(p.finished ? AnyButtonStyle(PrimaryButtonStyle()) : AnyButtonStyle(SecondaryButtonStyle()))
            }
        }
        .padding(20)
        .presentationDetents([.medium])
        .interactiveDismissDisabled(model.inbound.map { !$0.finished && $0.failure == nil } ?? false)
    }

    private func title(_ p: InboundProgress) -> String {
        if let failure = p.failure { return failure }
        return p.finished ? "Reçu" : "Réception de \(p.sender)"
    }

    private func detail(_ p: InboundProgress) -> String {
        if p.finished { return "\(p.fileCount) fichier\(p.fileCount > 1 ? "s" : "") dans « Reçus »." }
        if p.failure != nil { return "Les fichiers déjà arrivés sont gardés." }
        return "\(p.doneCount)/\(p.fileCount) · \(p.received.taille) sur \(p.total.taille)"
    }
}

/// L'envoi en cours : attente de l'autre, progression, fin.
struct OutgoingSheet: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 20) {
            if let t = model.outgoing {
                TransferRing(fraction: t.fraction, finished: t.phase == .done, failed: isFailed(t.phase))
                    .padding(.top, 32)
                VStack(spacing: 4) {
                    Text(title(t)).font(.title3.bold())
                    Text(detail(t)).foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center)
                Spacer(minLength: 0)
                switch t.phase {
                case .waiting, .sending:
                    Button("Annuler") { model.closeOutgoing() }.buttonStyle(SecondaryButtonStyle())
                case .done:
                    Button("Terminé") { model.closeOutgoing() }.buttonStyle(PrimaryButtonStyle())
                case .failed:
                    HStack(spacing: 12) {
                        Button("Fermer") { model.closeOutgoing() }.buttonStyle(SecondaryButtonStyle())
                        Button("Réessayer") {
                            let peer = t.peer
                            model.closeOutgoing()
                            model.send(to: peer)
                        }
                        .buttonStyle(PrimaryButtonStyle())
                    }
                }
            }
        }
        .padding(20)
        .presentationDetents([.medium])
        .interactiveDismissDisabled(model.outgoing?.phase == .sending)
    }

    private func isFailed(_ phase: OutgoingTransfer.Phase) -> Bool {
        if case .failed = phase { return true }
        return false
    }

    private func title(_ t: OutgoingTransfer) -> String {
        switch t.phase {
        case .waiting: "En attente de \(t.peer.info.alias)…"
        case .sending: "Envoi vers \(t.peer.info.alias)"
        case .done: "Envoyé"
        case .failed: "L'envoi n'a pas abouti"
        }
    }

    private func detail(_ t: OutgoingTransfer) -> String {
        switch t.phase {
        case .waiting: "L'autre appareil doit accepter."
        case .sending: "\(t.sent.taille) sur \(t.total.taille)"
        case .done: "\(t.items.count) élément\(t.items.count > 1 ? "s" : "") envoyé\(t.items.count > 1 ? "s" : "") à \(t.peer.info.alias)."
        case let .failed(message): message
        }
    }
}

/// Un message reçu : le lire, le copier, le partager.
struct MessageSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    let item: ReceivedItem
    @State private var copied = false

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(item.text ?? "")
                    .font(.body)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glCard()
                    .padding()
            }
            .navigationTitle("Message de \(item.sender)")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 10) {
                    if let link {
                        Button { openURL(link) } label: { Label("Ouvrir le lien", systemImage: "safari") }
                            .buttonStyle(SecondaryButtonStyle())
                    }
                    HStack(spacing: 12) {
                        ShareLink(item: item.text ?? "") { Label("Partager", systemImage: "square.and.arrow.up") }
                            .buttonStyle(SecondaryButtonStyle())
                        Button {
                            UIPasteboard.general.string = item.text
                            copied = true
                        } label: {
                            Label(copied ? "Copié" : "Copier", systemImage: copied ? "checkmark" : "doc.on.doc")
                        }
                        .buttonStyle(PrimaryButtonStyle())
                    }
                }
                .padding()
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    /// Le premier lien du message, s'il y en a un.
    private var link: URL? {
        guard let text = item.text,
              let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue),
              let match = detector.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return match.url
    }
}

/// L'anneau de progression des feuilles de transfert.
struct TransferRing: View {
    var fraction: Double
    var finished: Bool
    var failed: Bool

    var body: some View {
        ZStack {
            Circle().stroke(GL.primary.opacity(0.15), lineWidth: 10)
            Circle()
                .trim(from: 0, to: failed ? 0 : fraction)
                .stroke(GL.primary, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.25), value: fraction)
            Image(systemName: failed ? "xmark" : (finished ? "checkmark" : "arrow.up.arrow.down"))
                .font(.system(size: 34, weight: .bold))
                .foregroundStyle(failed ? GL.danger : GL.primary)
                .contentTransition(.symbolEffect(.replace))
        }
        .frame(width: 110, height: 110)
    }
}

/// Pour choisir le style d'un bouton selon l'état.
struct AnyButtonStyle: ButtonStyle {
    private let make: (Configuration) -> AnyView
    init<S: ButtonStyle>(_ style: S) { make = { AnyView(style.makeBody(configuration: $0)) } }
    func makeBody(configuration: Configuration) -> some View { make(configuration) }
}
