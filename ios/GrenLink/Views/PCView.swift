import SwiftUI
import UIKit

/// L'onglet PC : les PC grenOS appairés, même endormis, et ce qu'on peut leur demander.
struct PCView: View {
    @Environment(AppModel.self) private var model
    @State private var pairing: Peer?
    @State private var code = ""
    @State private var info: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(model.pcs) { pc in
                        PCCard(pc: pc, online: model.isOnline(pc), info: $info)
                    }

                    if !model.unpairedGrenOS.isEmpty {
                        SectionHeader(title: "PC grenOS à proximité")
                        ForEach(model.unpairedGrenOS) { peer in
                            HStack(spacing: 14) {
                                RoundIcon(symbol: "desktopcomputer")
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(peer.info.alias).font(.body.weight(.semibold))
                                    Text(peer.host).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Appairer") { code = ""; pairing = peer }
                                    .buttonStyle(.borderedProminent)
                                    .buttonBorderShape(.capsule)
                            }
                            .glCard(padding: 14)
                        }
                    }

                    if model.pcs.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("Piloter ton PC grenOS", systemImage: "desktopcomputer").font(.headline)
                            Text("Sur le PC, ouvre l'application GrenLink : elle affiche un code à six chiffres. Ton PC apparaît ci-dessus quand il est sur le même Wi-Fi ; touche « Appairer » et tape le code.")
                                .font(.subheadline).foregroundStyle(.secondary)
                            Text("Une fois appairé : le mettre en veille, le réveiller, le verrouiller, voir son écran, et parler à Claude Code.")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        .glCard()
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 24)
            }
            .refreshable {
                await model.scan()
                await model.refreshAllPCs()
            }
            .navigationTitle("PC")
            .navigationBarTitleDisplayMode(.inline)
            .glBackground()
            .task {
                await model.scan()
                await model.refreshAllPCs()
            }
            .alert("Appairer \(pairing?.info.alias ?? "le PC")", isPresented: Binding(get: { pairing != nil }, set: { if !$0 { pairing = nil } })) {
                TextField("123 456", text: $code)
                    .keyboardType(.numberPad)
                Button("Annuler", role: .cancel) {}
                Button("Appairer") {
                    guard let peer = pairing else { return }
                    let typed = code
                    Task {
                        if let error = await model.pair(peer, code: typed) { info = error } else { info = "\(peer.info.alias) est appairé." }
                    }
                }
            } message: {
                Text("Tape le code affiché dans GrenLink sur le PC.")
            }
            .alert(info ?? "", isPresented: Binding(get: { info != nil }, set: { if !$0 { info = nil } })) {
                Button("OK", role: .cancel) {}
            }
        }
    }
}

/// Un PC appairé : son état et ses boutons.
struct PCCard: View {
    @Environment(AppModel.self) private var model
    let pc: PairedPC
    let online: Bool
    @Binding var info: String?
    @State private var busy: String?
    @State private var confirmForget = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                RoundIcon(symbol: "desktopcomputer", color: online ? GL.primary : .secondary, size: 52)
                VStack(alignment: .leading, spacing: 3) {
                    Text(pc.nom).font(.title3.bold())
                    HStack(spacing: 6) {
                        Circle().fill(online ? Color.green : Color.orange).frame(width: 8, height: 8)
                        Text(online ? "Allumé · \(pc.host)" : "En veille ou éteint")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Menu {
                    Button(role: .destructive) { confirmForget = true } label: { Label("Oublier ce PC", systemImage: "trash") }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.title3)
                }
            }

            if online {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    NavigationLink { ScreenView(pc: pc) } label: { ActionTile(symbol: "display", title: "Voir l'écran") }
                    if pc.claude {
                        NavigationLink { ClaudeListView(pc: pc) } label: { ActionTile(symbol: "sparkles", title: "Claude") }
                    }
                    Button { run("verrouiller") } label: { ActionTile(symbol: "lock", title: "Verrouiller", busy: busy == "verrouiller") }
                    Button { run("veille") } label: { ActionTile(symbol: "moon.zzz", title: "Mettre en veille", busy: busy == "veille") }
                }
                .buttonStyle(.plain)
            } else if pc.reveil {
                Button {
                    busy = "reveil"
                    Task {
                        info = await model.wake(pc)
                        busy = nil
                    }
                } label: {
                    HStack {
                        if busy == "reveil" { ProgressView().tint(.white) } else { Image(systemName: "power") }
                        Text(busy == "reveil" ? "Réveil en cours…" : "Réveiller le PC")
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(busy != nil)
            } else {
                Text("Pour pouvoir le réveiller d'ici, active « Réveil à distance » dans GrenLink sur le PC.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .glCard()
        .confirmationDialog("Oublier \(pc.nom) ?", isPresented: $confirmForget, titleVisibility: .visible) {
            Button("Oublier", role: .destructive) { model.forget(pc) }
        } message: {
            Text("Il faudra un nouveau code pour l'appairer.")
        }
    }

    private func run(_ path: String) {
        busy = path
        Task {
            if let error = await model.command(pc, path) {
                info = error
            } else {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            }
            busy = nil
        }
    }
}

struct ActionTile: View {
    let symbol: String
    let title: String
    var busy = false

    var body: some View {
        VStack(spacing: 8) {
            if busy { ProgressView() } else { Image(systemName: symbol).font(.title2).foregroundStyle(GL.primary) }
            Text(title).font(.footnote.weight(.semibold)).foregroundStyle(.primary)
        }
        .frame(maxWidth: .infinity, minHeight: 76)
        .glassPlain(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

/// L'écran du PC, rafraîchi chaque seconde ; pincer pour zoomer.
struct ScreenView: View {
    let pc: PairedPC
    @State private var image: UIImage?
    @State private var error: String?
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var paused = false

    var body: some View {
        GeometryReader { geo in
            ScrollView([.horizontal, .vertical]) {
                Group {
                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(width: geo.size.width * scale)
                    } else if let error {
                        ContentUnavailableView("Écran indisponible", systemImage: "display.trianglebadge.exclamationmark", description: Text(error))
                            .frame(width: geo.size.width, height: geo.size.height)
                    } else {
                        ProgressView().frame(width: geo.size.width, height: geo.size.height)
                    }
                }
                .frame(minHeight: geo.size.height)
            }
            .gesture(MagnifyGesture()
                .onChanged { scale = min(5, max(1, lastScale * $0.magnification)) }
                .onEnded { _ in lastScale = scale })
        }
        .background(Color.black)
        .navigationTitle(pc.nom)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button { paused.toggle() } label: { Image(systemName: paused ? "play.fill" : "pause.fill") }
                .accessibilityLabel(paused ? "Reprendre" : "Pause")
        }
        .task {
            let width = Int(UIScreen.main.bounds.width * UIScreen.main.scale * 1.5)
            while !Task.isCancelled {
                if !paused {
                    do {
                        image = try await GrenOSClient.screen(pc, width: min(2560, width))
                        error = nil
                    } catch is CancellationError {
                        return
                    } catch {
                        if image == nil { self.error = AppModel.describe(error) }
                    }
                }
                try? await Task.sleep(for: .milliseconds(900))
            }
        }
    }
}
