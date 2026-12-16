import Foundation
import Network
import Security
import UIKit

/// Un PC grenOS appairé : on le garde même quand il dort, pour le réveiller.
struct PairedPC: Codable, Identifiable, Hashable {
    var fingerprint: String
    var nom: String
    var jeton: String
    var mac: String
    var wifi: Bool
    var reveil: Bool
    var claude: Bool
    var claudeMode: String
    var host: String
    var port: Int

    var id: String { fingerprint }

    var base: URL? { URL(string: "https://\(host):\(port)/api/grenos/v1") }
}

/// L'état que le PC renvoie (`/etat` et l'appairage).
struct PCState: Decodable {
    var nom: String
    var mac: String
    var wifi: Bool
    var reveil: Bool
    var claude: Bool
    var claudeMode: String
    var jeton: String?
}

struct ClaudeStatus: Decodable {
    var installe: Bool
    var connecte: Bool
    var mode: String
}

struct ClaudeConversation: Decodable, Identifiable, Hashable {
    var id: String
    var dossier: String
    var titre: String
    var date: TimeInterval

    var dossierCourt: String { (dossier as NSString).lastPathComponent }
}

struct ClaudeList: Decodable {
    var discussions: [ClaudeConversation]
    var enCours: [String]
    var dossiers: [String]
}

/// Un message d'une discussion : la personne, Claude, ou un outil utilisé.
struct ClaudeMessage: Decodable, Identifiable, Hashable {
    var id = UUID()
    var role: String
    var texte: String
    var nom: String?

    enum CodingKeys: String, CodingKey { case role, texte, nom }
}

/// Ce qui arrive pendant un tour de Claude.
enum ClaudeEvent {
    case session(String)
    case text(String)
    case tool(name: String, summary: String)
    case end(error: String?, denied: [String])
}

/// Les PC appairés vivent dans le trousseau : leur jeton ouvre le PC.
enum Keychain {
    private static let service = "app.grenos.grenlink"

    static func save(_ data: Data, account: String) {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account]
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }

    static func load(account: String) -> Data? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account,
                                    kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess else { return nil }
        return out as? Data
    }
}

/// Réveiller un PC qui dort : le « paquet magique » (6 × FF puis 16 fois
/// l'adresse matérielle), envoyé en UDP sur les ports 9 et 7.
///
/// La diffusion à tout le réseau demande à Apple l'autorisation
/// « multicast networking » ; sans elle, iOS la refuse et seul l'envoi
/// direct à la dernière adresse du PC part (il marche si le routeur se
/// souvient encore du PC).
enum WakeOnLAN {
    static func packet(mac: String) -> Data? {
        let bytes = mac.split(whereSeparator: { $0 == ":" || $0 == "-" }).compactMap { UInt8($0, radix: 16) }
        guard bytes.count == 6 else { return nil }
        var data = Data(repeating: 0xFF, count: 6)
        for _ in 0..<16 { data.append(contentsOf: bytes) }
        return data
    }

    /// Renvoie le nombre d'envois partis.
    static func send(mac: String, lastHost: String) async -> Int {
        guard let data = packet(mac: mac) else { return 0 }
        var targets = ["255.255.255.255", lastHost]
        if let iface = NetworkInfo.wifi() {
            targets.append(NetworkInfo.string(iface.address | ~iface.mask))
        }
        var sent = 0
        for target in Set(targets) {
            for port: UInt16 in [9, 7] where await sendOne(data, host: target, port: port) {
                sent += 1
            }
        }
        return sent
    }

    private static func sendOne(_ data: Data, host: String, port: UInt16) async -> Bool {
        let connection = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!, using: .udp)
        return await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            let once = Once()
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    connection.send(content: data, completion: .contentProcessed { error in
                        connection.cancel()
                        once.run { cont.resume(returning: error == nil) }
                    })
                case .failed, .waiting:
                    connection.cancel()
                    once.run { cont.resume(returning: false) }
                default: break
                }
            }
            connection.start(queue: .global())
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
                connection.cancel()
                once.run { cont.resume(returning: false) }
            }
        }
    }
}

/// Exécute une seule fois, même appelé de plusieurs fils.
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func run(_ body: () -> Void) {
        lock.lock()
        defer { lock.unlock() }
        guard !done else { return }
        done = true
        body()
    }
}

/// Parler au service grenOS d'un PC appairé (https, jeton).
enum GrenOSClient {
    enum Failure: LocalizedError {
        case message(String)
        var errorDescription: String? {
            switch self { case let .message(m): m }
        }
    }

    private static func request(_ pc: PairedPC, _ path: String, method: String = "GET",
                                query: [URLQueryItem] = [], body: Any? = nil) throws -> URLRequest {
        guard let base = pc.base, var components = URLComponents(url: base.appending(path: path), resolvingAgainstBaseURL: false)
        else { throw URLError(.badURL) }
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw URLError(.badURL) }
        var r = URLRequest(url: url)
        r.httpMethod = method
        r.setValue("Bearer \(pc.jeton)", forHTTPHeaderField: "Authorization")
        if let body {
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        return r
    }

    /// Le message d'erreur du PC, sinon un texte selon le code.
    private static func check(_ data: Data, _ response: URLResponse) throws {
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard !(200..<300).contains(code) else { return }
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let m = json["message"] as? String {
            throw Failure.message(m)
        }
        throw Failure.message(code == 401 ? "Ce téléphone n'est plus appairé avec ce PC." : "Le PC a répondu une erreur (\(code)).")
    }

    static func pair(host: String, port: Int, code: String, me: DeviceInfo) async throws -> PCState {
        guard let url = URL(string: "https://\(host):\(port)/api/grenos/v1/appairer") else { throw URLError(.badURL) }
        var r = URLRequest(url: url)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: ["code": code.filter(\.isNumber), "empreinte": me.fingerprint, "nom": me.alias])
        let (data, response) = try await Client.shared.quickLong.data(for: r)
        try check(data, response)
        return try JSONDecoder().decode(PCState.self, from: data)
    }

    static func state(_ pc: PairedPC) async throws -> PCState {
        let (data, response) = try await Client.shared.quick.data(for: request(pc, "etat"))
        try check(data, response)
        return try JSONDecoder().decode(PCState.self, from: data)
    }

    static func action(_ pc: PairedPC, _ path: String) async throws {
        let (data, response) = try await Client.shared.quickLong.data(for: request(pc, path, method: "POST"))
        try check(data, response)
    }

    static func screen(_ pc: PairedPC, width: Int) async throws -> UIImage {
        let (data, response) = try await Client.shared.quickLong.data(for: request(pc, "ecran", query: [URLQueryItem(name: "largeur", value: String(width))]))
        try check(data, response)
        guard let image = UIImage(data: data) else { throw Failure.message("Image illisible.") }
        return image
    }

    static func claudeStatus(_ pc: PairedPC) async throws -> ClaudeStatus {
        let (data, response) = try await Client.shared.quickLong.data(for: request(pc, "claude/etat"))
        try check(data, response)
        return try JSONDecoder().decode(ClaudeStatus.self, from: data)
    }

    static func conversations(_ pc: PairedPC) async throws -> ClaudeList {
        let (data, response) = try await Client.shared.quickLong.data(for: request(pc, "claude/discussions"))
        try check(data, response)
        return try JSONDecoder().decode(ClaudeList.self, from: data)
    }

    static func messages(_ pc: PairedPC, id: String) async throws -> [ClaudeMessage] {
        struct Wrapper: Decodable { var messages: [ClaudeMessage] }
        let (data, response) = try await Client.shared.quickLong.data(for: request(pc, "claude/messages", query: [URLQueryItem(name: "id", value: id)]))
        try check(data, response)
        return try JSONDecoder().decode(Wrapper.self, from: data).messages
    }

    static func stop(_ pc: PairedPC, id: String) async {
        _ = try? await Client.shared.quickLong.data(for: request(pc, "claude/arreter", method: "POST", query: [URLQueryItem(name: "id", value: id)]))
    }

    /// Un tour de Claude : les événements arrivent au fil de l'eau.
    static func send(_ pc: PairedPC, conversation: String?, folder: String?, message: String) -> AsyncThrowingStream<ClaudeEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var body: [String: Any] = ["message": message]
                    if let conversation { body["id"] = conversation }
                    if let folder { body["dossier"] = folder }
                    let r = try request(pc, "claude/envoyer", method: "POST", body: body)
                    let (bytes, response) = try await Client.shared.long.bytes(for: r)
                    let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                    if !(200..<300).contains(code) {
                        var data = Data()
                        for try await b in bytes { data.append(b) }
                        try check(data, response)
                    }
                    for try await line in bytes.lines {
                        guard let json = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
                        switch json["type"] as? String {
                        case "session": if let id = json["id"] as? String { continuation.yield(.session(id)) }
                        case "texte": continuation.yield(.text(json["texte"] as? String ?? ""))
                        case "outil": continuation.yield(.tool(name: json["nom"] as? String ?? "", summary: json["resume"] as? String ?? ""))
                        case "fin": continuation.yield(.end(error: json["erreur"] as? String, denied: json["refus"] as? [String] ?? []))
                        default: break
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
