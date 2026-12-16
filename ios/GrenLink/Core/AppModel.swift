import Foundation
import Observation
import SwiftUI
import UIKit

/// Ce qu'on s'apprête à envoyer.
struct OutgoingItem: Identifiable, Hashable {
    let id = UUID().uuidString
    var name: String
    var size: Int64
    /// Le fichier, copié dans le dossier temporaire de l'app.
    var url: URL?
    /// Ou un message.
    var text: String?

    var mime: String { text != nil ? "text/plain" : MIME.type(forFileName: name) }
    var symbol: String { text != nil ? "text.bubble" : UTTypeLookup.symbol(forFileName: name) }
}

/// Ce qu'on a reçu : un fichier rangé dans « Reçus », ou un message.
struct ReceivedItem: Identifiable, Codable, Hashable {
    var id = UUID().uuidString
    var name: String
    var fileName: String?
    var text: String?
    var size: Int64
    var sender: String
    var date: Date

    var url: URL? { fileName.map { AppModel.receivedFolder.appending(path: $0) } }
    var symbol: String { text != nil ? "text.bubble" : UTTypeLookup.symbol(forFileName: name) }
}

/// Une demande d'envoi qui attend la réponse de l'utilisateur.
struct IncomingRequest: Identifiable {
    let id = UUID()
    var sender: DeviceInfo
    var files: [FileDTO]
    var totalSize: Int64 { files.reduce(0) { $0 + $1.size } }
}

/// La réception en cours, pour la feuille de progression.
struct InboundProgress {
    var sender: String
    var fileCount: Int
    var doneCount = 0
    var total: Int64
    var received: Int64 = 0
    var finished = false
    var failure: String?

    var fraction: Double { total > 0 ? min(1, Double(received) / Double(total)) : (finished ? 1 : 0) }
}

/// L'envoi en cours.
struct OutgoingTransfer {
    enum Phase: Equatable { case waiting, sending, done, failed(String) }
    var peer: Peer
    var items: [OutgoingItem]
    var phase: Phase = .waiting
    var sessionId: String?
    var sent: Int64 = 0
    var total: Int64 { items.reduce(0) { $0 + $1.size } }
    var fraction: Double { total > 0 ? min(1, Double(sent) / Double(total)) : (phase == .done ? 1 : 0) }
}

/// Une session de réception, côté serveur.
private final class ReceiveSession {
    let id = UUID().uuidString
    let sender: DeviceInfo
    var files: [String: FileDTO]
    var tokens: [String: String] = [:]
    var bytes: [String: Int64] = [:]
    var done: Set<String> = []
    var lastActivity = Date()
    var cancelled = false

    init(sender: DeviceInfo, files: [String: FileDTO]) {
        self.sender = sender
        self.files = files
        for id in files.keys { tokens[id] = UUID().uuidString }
    }
}

@MainActor
@Observable
final class AppModel {
    // MARK: Réglages

    var alias: String { didSet { defaults.set(alias, forKey: "alias") } }
    var autoAccept: Bool { didSet { defaults.set(autoAccept, forKey: "autoAccept") } }
    /// "system", "light" ou "dark".
    var appearance: String { didSet { defaults.set(appearance, forKey: "appearance") } }
    let fingerprint: String

    var colorScheme: ColorScheme? {
        switch appearance {
        case "light": .light
        case "dark": .dark
        default: nil
        }
    }

    // MARK: État

    var serverError: String?
    var address: String?
    var peers: [Peer] = []
    var scanning = false
    var selection: [OutgoingItem] = []
    var outgoing: OutgoingTransfer?
    var incoming: IncomingRequest?
    var inbound: InboundProgress?
    var received: [ReceivedItem] = []
    /// Un message reçu, à montrer tout de suite.
    var message: ReceivedItem?
    /// Les PC grenOS appairés, gardés même quand ils dorment.
    var pcs: [PairedPC] = [] { didSet { savePCs() } }

    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private let server = HTTPServer()
    @ObservationIgnored private var decision: CheckedContinuation<Bool, Never>?
    @ObservationIgnored private var session: ReceiveSession?
    @ObservationIgnored private var sendTask: Task<Void, Never>?
    @ObservationIgnored private var foundThisScan: Set<String> = []

    nonisolated static let receivedFolder: URL = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let folder = docs.appending(path: "Reçus", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    nonisolated private static let historyFile: URL = {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        return support.appending(path: "historique.json")
    }()

    nonisolated static let outgoingFolder: URL = FileManager.default.temporaryDirectory.appending(path: "envoi", directoryHint: .isDirectory)

    init() {
        let d = UserDefaults.standard
        let fp = d.string(forKey: "fingerprint") ?? UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let name = d.string(forKey: "alias") ?? AppModel.randomAlias()
        fingerprint = fp
        alias = name
        autoAccept = d.bool(forKey: "autoAccept")
        appearance = d.string(forKey: "appearance") ?? "system"
        d.set(fp, forKey: "fingerprint")
        d.set(name, forKey: "alias")
        if let data = try? Data(contentsOf: AppModel.historyFile),
           let items = try? JSONDecoder().decode([ReceivedItem].self, from: data) {
            received = items
        }
        if let data = d.data(forKey: "peers"), let saved = try? JSONDecoder().decode([Peer].self, from: data) {
            peers = saved
        }
        if let data = Keychain.load(account: "pcs"), let saved = try? JSONDecoder().decode([PairedPC].self, from: data) {
            pcs = saved
        }
        // Les copies d'un envoi précédent ne servent plus.
        try? FileManager.default.removeItem(at: AppModel.outgoingFolder)
    }

    /// Un nom pour se reconnaître : « Loutre Calme », « Panda Agile »…
    static func randomAlias() -> String {
        let animals = ["Loutre", "Panda", "Renard", "Hibou", "Koala", "Lynx", "Dauphin", "Castor", "Faucon", "Phoque", "Lama", "Tigre", "Colibri", "Manchot", "Écureuil", "Bison"]
        let adjectives = ["Calme", "Agile", "Rapide", "Sage", "Brave", "Habile", "Libre", "Lucide", "Fidèle", "Tranquille", "Solide", "Discret"]
        return "\(animals.randomElement()!) \(adjectives.randomElement()!)"
    }

    func me() -> DeviceInfo {
        DeviceInfo(alias: alias, version: Wire.version, deviceModel: UIDevice.current.model, deviceType: "mobile",
                   fingerprint: fingerprint, port: Int(Wire.port), protocol: "http", download: false)
    }

    // MARK: Serveur

    func startServer() {
        address = NetworkInfo.wifi()?.addressString
        server.onState = { [weak self] error in
            Task { @MainActor in self?.serverError = error }
        }
        server.start(port: Wire.port) { [weak self] request, connection in
            guard let self else { return .status(500) }
            return await self.handle(request, connection)
        }
    }

    func stopServer() {
        server.stop()
    }

    nonisolated func handle(_ request: HTTPRequest, _ connection: HTTPConnection) async -> HTTPResponse {
        guard request.path.hasPrefix(Wire.base) else { return .status(404) }
        let route = String(request.path.dropFirst(Wire.base.count))
        switch (request.method, route) {
        case ("GET", "/info"), ("POST", "/info"):
            let info = await me()
            return .json(info)
        case ("POST", "/register"):
            guard let body = try? await connection.readBody(),
                  let info = try? JSONDecoder().decode(DeviceInfo.self, from: body) else { return .status(400) }
            await registered(info, host: request.remoteHost)
            let mine = await me()
            return .json(mine)
        case ("POST", "/prepare-upload"):
            guard let body = try? await connection.readBody(),
                  let prepare = try? JSONDecoder().decode(PrepareUploadRequest.self, from: body) else { return .status(400) }
            return await prepareUpload(prepare, host: request.remoteHost)
        case ("POST", "/upload"):
            return await receiveUpload(request, connection)
        case ("POST", "/cancel"):
            await cancelIncoming(sessionId: request.query["sessionId"])
            return .status(200)
        default:
            return .status(404)
        }
    }

    private func registered(_ info: DeviceInfo, host: String?) {
        guard let host, info.fingerprint != fingerprint else { return }
        let port = info.port ?? Int(Wire.port)
        add(Peer(info: info, host: host, port: port, scheme: info.protocol ?? "https"))
    }

    private func prepareUpload(_ request: PrepareUploadRequest, host: String?) async -> HTTPResponse {
        registered(request.info, host: host)
        // Une session abandonnée par l'autre (Wi-Fi coupé) ne bloque pas tout.
        if let s = session, Date().timeIntervalSince(s.lastActivity) > 60 {
            session = nil
        }
        if session != nil || incoming != nil { return .status(409, "Déjà occupé") }
        let files = Array(request.files.values)
        guard !files.isEmpty else { return .status(400) }

        // Un message : on le montre, rien d'autre à transférer.
        if files.count == 1, let text = files[0].preview, files[0].fileType.hasPrefix("text/") {
            let item = ReceivedItem(name: text, text: text, size: Int64(text.utf8.count), sender: request.info.alias, date: Date())
            record(item)
            message = item
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            return .status(204)
        }

        let accepted: Bool
        if autoAccept {
            accepted = true
        } else {
            accepted = await ask(IncomingRequest(sender: request.info, files: files.sorted { $0.fileName < $1.fileName }))
        }
        guard accepted else { return .status(403, "Refusé") }
        let s = ReceiveSession(sender: request.info, files: request.files)
        session = s
        inbound = InboundProgress(sender: request.info.alias, fileCount: files.count, total: files.reduce(0) { $0 + $1.size })
        return .json(PrepareUploadResponse(sessionId: s.id, files: s.tokens))
    }

    private func ask(_ request: IncomingRequest) async -> Bool {
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        incoming = request
        let id = request.id
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(90))
            if self?.incoming?.id == id { self?.answer(false) }
        }
        return await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            MainActor.assumeIsolated { self.decision = cont }
        }
    }

    /// La réponse de l'utilisateur à une demande d'envoi.
    func answer(_ accepted: Bool) {
        let cont = decision
        decision = nil
        incoming = nil
        cont?.resume(returning: accepted)
    }

    /// Où écrire un fichier annoncé, si la demande est valable.
    private func beginFile(sessionId: String, fileId: String, token: String) -> URL? {
        guard let s = session, s.id == sessionId, !s.cancelled, s.tokens[fileId] == token,
              !s.done.contains(fileId), let file = s.files[fileId] else { return nil }
        s.lastActivity = Date()
        return AppModel.reserveName(for: file.fileName)
    }

    /// Un nom libre dans « Reçus » : « photo.jpg », puis « photo (2).jpg »…
    /// Le fichier est créé tout de suite : deux envois simultanés du même nom
    /// ne s'écrasent pas.
    nonisolated static func reserveName(for proposed: String) -> URL {
        var name = (proposed as NSString).lastPathComponent
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty || name == "." || name == ".." { name = "fichier" }
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = receivedFolder.appending(path: name)
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path(percentEncoded: false)) {
            candidate = receivedFolder.appending(path: ext.isEmpty ? "\(base) (\(n))" : "\(base) (\(n)).\(ext)")
            n += 1
        }
        FileManager.default.createFile(atPath: candidate.path(percentEncoded: false), contents: nil)
        return candidate
    }

    nonisolated private func receiveUpload(_ request: HTTPRequest, _ connection: HTTPConnection) async -> HTTPResponse {
        guard let sid = request.query["sessionId"], let fid = request.query["fileId"], let token = request.query["token"]
        else { return .status(400) }
        guard let target = await beginFile(sessionId: sid, fileId: fid, token: token) else { return .status(403) }
        do {
            let handle = try FileHandle(forWritingTo: target)
            defer { try? handle.close() }
            var written: Int64 = 0
            var lastReport = Date.distantPast
            while let piece = try await connection.nextBodyChunk() {
                try handle.write(contentsOf: piece)
                written += Int64(piece.count)
                if Date().timeIntervalSince(lastReport) > 0.15 {
                    lastReport = Date()
                    let alive = await progress(sessionId: sid, fileId: fid, bytes: written)
                    if !alive { throw CancellationError() }
                }
            }
            await finishFile(sessionId: sid, fileId: fid, bytes: written, url: target)
            return .status(200)
        } catch {
            try? FileManager.default.removeItem(at: target)
            await failFile(sessionId: sid)
            return .status(500)
        }
    }

    /// Faux si la session n'existe plus (annulée).
    private func progress(sessionId: String, fileId: String, bytes: Int64) -> Bool {
        guard let s = session, s.id == sessionId, !s.cancelled else { return false }
        s.bytes[fileId] = bytes
        s.lastActivity = Date()
        inbound?.received = s.bytes.values.reduce(0, +)
        return true
    }

    private func finishFile(sessionId: String, fileId: String, bytes: Int64, url: URL) {
        guard let s = session, s.id == sessionId, s.files[fileId] != nil else { return }
        s.bytes[fileId] = bytes
        s.done.insert(fileId)
        record(ReceivedItem(name: url.lastPathComponent, fileName: url.lastPathComponent, size: bytes,
                            sender: s.sender.alias, date: Date()))
        inbound?.received = s.bytes.values.reduce(0, +)
        inbound?.doneCount = s.done.count
        if s.done.count == s.files.count {
            inbound?.finished = true
            session = nil
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
    }

    private func failFile(sessionId: String) {
        guard let s = session, s.id == sessionId else { return }
        if s.cancelled {
            inbound?.failure = "L'envoi a été annulé."
        } else {
            inbound?.failure = "La réception a été interrompue."
        }
        session = nil
    }

    private func cancelIncoming(sessionId: String?) {
        if incoming != nil, session == nil {
            // Annulé pendant qu'on hésitait.
            answer(false)
            return
        }
        guard let s = session, sessionId == nil || s.id == sessionId else { return }
        s.cancelled = true
        session = nil
        inbound?.failure = "L'autre appareil a annulé l'envoi."
    }

    /// Fermer la feuille de réception ; une réception encore en cours est annulée.
    func dismissInbound() {
        if let s = session {
            s.cancelled = true
            session = nil
        }
        inbound = nil
    }

    // MARK: Historique

    private func record(_ item: ReceivedItem) {
        received.insert(item, at: 0)
        if received.count > 200 { received.removeLast(received.count - 200) }
        saveHistory()
    }

    func delete(_ item: ReceivedItem) {
        if let url = item.url { try? FileManager.default.removeItem(at: url) }
        received.removeAll { $0.id == item.id }
        saveHistory()
    }

    func clearHistory() {
        received.removeAll()
        saveHistory()
    }

    private func saveHistory() {
        if let data = try? JSONEncoder().encode(received) {
            try? data.write(to: AppModel.historyFile, options: .atomic)
        }
    }

    // MARK: Recherche des appareils

    private func add(_ peer: Peer) {
        guard peer.info.fingerprint != fingerprint else { return }
        foundThisScan.insert(peer.id)
        if let i = pcs.firstIndex(where: { $0.fingerprint == peer.id }), pcs[i].host != peer.host || pcs[i].port != peer.port {
            pcs[i].host = peer.host
            pcs[i].port = peer.port
        }
        if let i = peers.firstIndex(where: { $0.id == peer.id || ($0.host == peer.host && $0.port == peer.port) }) {
            peers[i] = peer
        } else {
            peers.append(peer)
        }
        peers.sort { $0.info.alias.localizedCaseInsensitiveCompare($1.info.alias) == .orderedAscending }
        savePeers()
    }

    private func savePeers() {
        if let data = try? JSONEncoder().encode(peers) { defaults.set(data, forKey: "peers") }
    }

    /// Interroger tout le Wi-Fi : les appareils déjà connus d'abord, puis
    /// chaque adresse du réseau.
    func scan() async {
        guard !scanning else { return }
        scanning = true
        defer { scanning = false }
        foundThisScan = []
        let me = me()
        let port = Int(Wire.port)
        guard let iface = NetworkInfo.wifi() else {
            address = nil
            return
        }
        address = iface.addressString
        let known = peers.map(\.host)
        let hosts = known + iface.neighbours.filter { !known.contains($0) }
        await withTaskGroup(of: Peer?.self) { group in
            var next = hosts.makeIterator()
            for _ in 0..<48 {
                guard let host = next.next() else { break }
                group.addTask { await Client.shared.probe(host: host, port: port, me: me) }
            }
            for await peer in group {
                if let peer { add(peer) }
                if let host = next.next() {
                    group.addTask { await Client.shared.probe(host: host, port: port, me: me) }
                }
            }
        }
        // Ceux qui n'ont pas répondu cette fois sont partis.
        peers.removeAll { !foundThisScan.contains($0.id) }
        savePeers()
    }

    /// Ajouter un appareil par son adresse IP ; renvoie une erreur à afficher.
    func addManually(_ input: String) async -> String? {
        var host = input.trimmingCharacters(in: .whitespacesAndNewlines)
        var port = Int(Wire.port)
        if let colon = host.lastIndex(of: ":"), let p = Int(host[host.index(after: colon)...]) {
            port = p
            host = String(host[..<colon])
        }
        guard !host.isEmpty else { return "Écris une adresse, par exemple 192.168.1.20." }
        guard let peer = await Client.shared.probe(host: host, port: port, me: me()) else {
            return "Aucun appareil ne répond à \(host). Vérifie que l'app est ouverte de l'autre côté et que vous êtes sur le même Wi-Fi."
        }
        add(peer)
        return nil
    }

    // MARK: Sélection

    nonisolated static func newOutgoingFolder() -> URL {
        let dir = outgoingFolder.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    nonisolated static func size(of url: URL) -> Int64 {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))
        return (attributes?[.size] as? NSNumber)?.int64Value ?? 0
    }

    /// Des fichiers choisis dans l'app Fichiers : copiés tout de suite, l'accès
    /// accordé par le sélecteur ne dure pas.
    func addFiles(_ urls: [URL]) {
        for url in urls {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let copy = AppModel.newOutgoingFolder().appending(path: url.lastPathComponent)
            do {
                try FileManager.default.copyItem(at: url, to: copy)
                selection.append(OutgoingItem(name: url.lastPathComponent, size: AppModel.size(of: copy), url: copy))
            } catch {
                continue
            }
        }
    }

    func addFile(at url: URL) {
        selection.append(OutgoingItem(name: url.lastPathComponent, size: AppModel.size(of: url), url: url))
    }

    func addText(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        selection.append(OutgoingItem(name: "message.txt", size: Int64(t.utf8.count), text: t))
    }

    func remove(_ item: OutgoingItem) {
        selection.removeAll { $0.id == item.id }
        if let url = item.url { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    }

    func clearSelection() {
        for item in selection { remove(item) }
    }

    // MARK: Envoi

    func send(to peer: Peer) {
        guard !selection.isEmpty, outgoing == nil else { return }
        let items = selection
        outgoing = OutgoingTransfer(peer: peer, items: items)
        sendTask = Task { await runSend(to: peer, items: items) }
    }

    private func runSend(to peer: Peer, items: [OutgoingItem]) async {
        var files: [String: FileDTO] = [:]
        for item in items {
            files[item.id] = FileDTO(id: item.id, fileName: item.name, size: item.size, fileType: item.mime,
                                     sha256: nil, preview: item.text)
        }
        do {
            let result = try await Client.shared.prepareUpload(to: peer, request: PrepareUploadRequest(info: me(), files: files))
            guard case let .accepted(response) = result else {
                outgoing?.phase = .done
                outgoing?.sent = outgoing?.total ?? 0
                return
            }
            outgoing?.sessionId = response.sessionId
            outgoing?.phase = .sending
            var offset: Int64 = 0
            for item in items {
                try Task.checkCancellation()
                guard let token = response.files[item.id] else {
                    offset += item.size
                    continue
                }
                let file: URL
                if let url = item.url {
                    file = url
                } else {
                    file = AppModel.newOutgoingFolder().appending(path: item.name)
                    try Data((item.text ?? "").utf8).write(to: file)
                }
                let start = offset
                try await Client.shared.upload(to: peer, sessionId: response.sessionId, fileId: item.id, token: token, file: file) { sent in
                    Task { @MainActor [weak self] in
                        if self?.outgoing?.phase == .sending { self?.outgoing?.sent = start + sent }
                    }
                }
                offset += item.size
                outgoing?.sent = offset
            }
            outgoing?.phase = .done
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } catch is CancellationError {
            return
        } catch let error as URLError where error.code == .cancelled {
            return
        } catch {
            outgoing?.phase = .failed(Self.describe(error))
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
    }

    static func describe(_ error: Error) -> String {
        if let e = error as? Client.SendError { return e.localizedDescription }
        if let e = error as? URLError {
            switch e.code {
            case .timedOut: return "L'autre appareil n'a pas répondu à temps."
            case .cannotConnectToHost, .cannotFindHost, .networkConnectionLost, .notConnectedToInternet:
                return "Impossible de joindre l'autre appareil. Vérifie qu'il est sur le même Wi-Fi et que son app est ouverte."
            default: break
            }
        }
        return error.localizedDescription
    }

    /// Fermer la feuille d'envoi ; un envoi en cours est annulé chez les deux.
    func closeOutgoing() {
        if let t = outgoing, t.phase == .waiting || t.phase == .sending {
            sendTask?.cancel()
            if let sid = t.sessionId {
                let peer = t.peer
                Task { await Client.shared.cancel(peer: peer, sessionId: sid) }
            }
        } else if outgoing?.phase == .done {
            clearSelection()
        }
        sendTask = nil
        outgoing = nil
    }
}
