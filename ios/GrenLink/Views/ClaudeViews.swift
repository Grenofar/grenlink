import SwiftUI
import UIKit

/// Les discussions Claude Code du PC : les reprendre, ou en commencer une.
struct ClaudeListView: View {
    let pc: PairedPC
    @State private var list: ClaudeList?
    @State private var status: ClaudeStatus?
    @State private var error: String?
    @State private var choosingFolder = false
    @State private var newChat: NewChat?

    struct NewChat: Identifiable, Hashable {
        let id = UUID()
        var folder: String
    }

    var body: some View {
        List {
            if let status, !status.connecte {
                Section {
                    Label {
                        Text("Claude Code n'est pas connecté sur le PC. Dans GrenLink sur le PC, touche « Connecter Claude Code… ».")
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                    .font(.subheadline)
                }
            }
            if let error {
                Section { Text(error).foregroundStyle(GL.danger) }
            }
            if let list {
                Section {
                    ForEach(list.discussions) { conversation in
                        NavigationLink(value: conversation) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(conversation.titre).font(.body.weight(.semibold)).lineLimit(2)
                                    if list.enCours.contains(conversation.id) {
                                        Spacer()
                                        ProgressView().controlSize(.small)
                                    }
                                }
                                Text("\(conversation.dossierCourt) · \(Date(timeIntervalSince1970: conversation.date).formatted(.relative(presentation: .named)))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                } header: {
                    Text("Discussions récentes")
                } footer: {
                    Text("Ce sont les discussions de Claude Code sur \(pc.nom) : celles commencées au PC se reprennent ici, et inversement.")
                }
            } else if error == nil {
                HStack { Spacer(); ProgressView(); Spacer() }
            }
        }
        .scrollContentBackground(.hidden)
        .background { GLBackground() }
        .navigationTitle("Claude")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: ClaudeConversation.self) { conversation in
            ClaudeChatView(pc: pc, conversation: conversation.id, folder: conversation.dossier, title: conversation.titre)
        }
        .navigationDestination(item: $newChat) { chat in
            ClaudeChatView(pc: pc, conversation: nil, folder: chat.folder, title: "Nouvelle discussion")
        }
        .toolbar {
            Button { choosingFolder = true } label: { Image(systemName: "square.and.pencil") }
                .accessibilityLabel("Nouvelle discussion")
                .disabled(list == nil)
        }
        .confirmationDialog("Dans quel dossier ?", isPresented: $choosingFolder, titleVisibility: .visible) {
            ForEach(list?.dossiers ?? [], id: \.self) { folder in
                Button((folder as NSString).lastPathComponent.isEmpty ? folder : (folder as NSString).lastPathComponent) {
                    newChat = NewChat(folder: folder)
                }
            }
        } message: {
            Text("Claude travaillera dans ce dossier du PC.")
        }
        .refreshable { await load() }
        .task { await load() }
    }

    private func load() async {
        do {
            async let s = GrenOSClient.claudeStatus(pc)
            async let l = GrenOSClient.conversations(pc)
            let (newStatus, newList) = try await (s, l)
            status = newStatus
            list = newList
            error = nil
        } catch {
            self.error = AppModel.describe(error)
        }
    }
}

/// Une discussion avec Claude, comme dans une app de messagerie.
struct ClaudeChatView: View {
    let pc: PairedPC
    @State var conversation: String?
    let folder: String
    let title: String

    @State private var messages: [ClaudeMessage] = []
    @State private var draft = ""
    @State private var running = false
    @State private var loading = false
    @State private var error: String?
    @State private var task: Task<Void, Never>?
    @FocusState private var focused: Bool

    init(pc: PairedPC, conversation: String?, folder: String, title: String) {
        self.pc = pc
        _conversation = State(initialValue: conversation)
        self.folder = folder
        self.title = title
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if loading { HStack { Spacer(); ProgressView(); Spacer() }.padding() }
                    if messages.isEmpty && !loading {
                        VStack(spacing: 8) {
                            Image(systemName: "sparkles").font(.largeTitle).foregroundStyle(GL.primary)
                            Text("Demande quelque chose à Claude").font(.headline)
                            Text("Il travaille sur \(pc.nom), dans \((folder as NSString).lastPathComponent).")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 60)
                    }
                    ForEach(messages) { message in
                        MessageBubble(message: message).id(message.id)
                    }
                    if running {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Claude travaille…").font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 4)
                        .id("travail")
                    }
                    if let error {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline)
                            .foregroundStyle(GL.danger)
                            .padding(12)
                            .background(GL.danger.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
                            .id("erreur")
                    }
                    Color.clear.frame(height: 1).id("bas")
                }
                .padding()
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: messages.count) { _, _ in withAnimation { proxy.scrollTo("bas", anchor: .bottom) } }
            .onChange(of: running) { _, _ in withAnimation { proxy.scrollTo("bas", anchor: .bottom) } }
        }
        .background { GLBackground() }
        .safeAreaInset(edge: .bottom) { inputBar }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .onDisappear { task?.cancel() }
    }

    private var inputBar: some View {
        HStack(alignment: .bottom, spacing: 10) {
            TextField("Message à Claude", text: $draft, axis: .vertical)
                .lineLimit(1...6)
                .focused($focused)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .glassPlain(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            if running {
                Button { stop() } label: {
                    Image(systemName: "stop.fill").font(.body.weight(.bold)).foregroundStyle(.white)
                        .frame(width: 42, height: 42).background(GL.danger, in: Circle())
                }
                .accessibilityLabel("Arrêter")
            } else {
                Button { send() } label: {
                    Image(systemName: "arrow.up").font(.body.weight(.bold)).foregroundStyle(.white)
                        .frame(width: 42, height: 42).background(GL.primary, in: Circle())
                }
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel("Envoyer")
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func load() async {
        guard let conversation, messages.isEmpty else { return }
        loading = true
        defer { loading = false }
        do {
            messages = try await GrenOSClient.messages(pc, id: conversation)
        } catch {
            self.error = AppModel.describe(error)
        }
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !running else { return }
        draft = ""
        error = nil
        messages.append(ClaudeMessage(role: "user", texte: text))
        running = true
        task = Task {
            do {
                for try await event in GrenOSClient.send(pc, conversation: conversation, folder: folder, message: text) {
                    switch event {
                    case let .session(id): conversation = id
                    case let .text(t): messages.append(ClaudeMessage(role: "assistant", texte: t))
                    case let .tool(name, summary): messages.append(ClaudeMessage(role: "outil", texte: summary, nom: name))
                    case let .end(err, denied):
                        if let err { error = err }
                        if !denied.isEmpty {
                            let list = denied.joined(separator: "\n")
                            messages.append(ClaudeMessage(role: "refus", texte: "Refusé par le mode choisi sur le PC :\n\(list)"))
                        }
                    }
                }
            } catch is CancellationError {
            } catch let e as URLError where e.code == .cancelled {
            } catch {
                self.error = AppModel.describe(error)
            }
            running = false
        }
    }

    private func stop() {
        if let conversation { Task { await GrenOSClient.stop(pc, id: conversation) } }
    }
}

/// Une bulle : la personne à droite, Claude à gauche, les outils en petit.
struct MessageBubble: View {
    let message: ClaudeMessage

    var body: some View {
        switch message.role {
        case "user":
            HStack {
                Spacer(minLength: 48)
                Text(message.texte)
                    .textSelection(.enabled)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .foregroundStyle(.white)
                    .background(GL.primary, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        case "outil":
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: symbol).font(.caption).foregroundStyle(.secondary).frame(width: 16)
                VStack(alignment: .leading, spacing: 2) {
                    Text(message.nom ?? "Outil").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    if !message.texte.isEmpty {
                        Text(message.texte).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(3)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        case "refus":
            Label(message.texte, systemImage: "hand.raised.fill")
                .font(.caption)
                .foregroundStyle(.orange)
                .padding(10)
                .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
        default:
            HStack {
                Text(markdown)
                    .textSelection(.enabled)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .glassPlain(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                Spacer(minLength: 24)
            }
        }
    }

    private var markdown: AttributedString {
        (try? AttributedString(markdown: message.texte, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(message.texte)
    }

    private var symbol: String {
        switch message.nom ?? "" {
        case "Bash": "terminal"
        case "Read": "doc.text.magnifyingglass"
        case "Edit", "Write", "NotebookEdit": "pencil"
        case "Grep", "Glob": "magnifyingglass"
        case "WebFetch", "WebSearch": "globe"
        default: "wrench.and.screwdriver"
        }
    }
}
