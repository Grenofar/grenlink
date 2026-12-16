import Foundation

/// Parler aux autres appareils : se présenter, demander l'envoi, envoyer.
///
/// Les appareils de la maison n'ont pas de certificat signé par une autorité :
/// en https, ils présentent un certificat qu'ils ont fabriqué eux-mêmes. On
/// l'accepte, mais seulement pour une adresse du réseau local.
final class Client: NSObject, URLSessionDelegate {
    static let shared = Client()

    /// Pour la recherche : on abandonne vite une adresse où personne ne répond.
    private(set) lazy var quick: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 2
        c.timeoutIntervalForResource = 4
        c.waitsForConnectivity = false
        c.httpMaximumConnectionsPerHost = 2
        return URLSession(configuration: c, delegate: self, delegateQueue: nil)
    }()

    /// Pour l'envoi : l'autre personne a le temps d'accepter, un gros fichier
    /// a le temps de passer.
    private(set) lazy var slow: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 120
        c.timeoutIntervalForResource = 24 * 3600
        c.waitsForConnectivity = false
        return URLSession(configuration: c, delegate: self, delegateQueue: nil)
    }()

    /// Pour les demandes au PC (écran, veille) : quelques secondes de plus.
    private(set) lazy var quickLong: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 15
        c.timeoutIntervalForResource = 60
        c.waitsForConnectivity = false
        return URLSession(configuration: c, delegate: self, delegateQueue: nil)
    }()

    /// Pour Claude : un tour peut réfléchir ou lancer une commande longtemps
    /// sans rien écrire.
    private(set) lazy var long: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 1800
        c.timeoutIntervalForResource = 4 * 3600
        c.waitsForConnectivity = false
        return URLSession(configuration: c, delegate: self, delegateQueue: nil)
    }()

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust,
           Client.isLocal(challenge.protectionSpace.host) {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }

    /// Une adresse privée (RFC 1918), de lien local, ou un nom en .local.
    static func isLocal(_ host: String) -> Bool {
        if host.hasSuffix(".local") { return true }
        let p = host.split(separator: ".").compactMap { Int($0) }
        guard p.count == 4 else { return host.hasPrefix("fe80") || host.hasPrefix("fd") }
        return p[0] == 10 || (p[0] == 172 && (16...31).contains(p[1])) || (p[0] == 192 && p[1] == 168) || (p[0] == 169 && p[1] == 254)
    }

    private static func post(_ url: URL, json: Data) -> URLRequest {
        var r = URLRequest(url: url)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = json
        return r
    }

    /// Se présenter à une adresse : renvoie l'appareil s'il parle notre protocole.
    func register(host: String, port: Int, scheme: String, me: DeviceInfo) async throws -> Peer {
        guard let url = URL(string: "\(scheme)://\(host):\(port)\(Wire.base)/register") else { throw URLError(.badURL) }
        let (data, response) = try await quick.data(for: Client.post(url, json: JSONEncoder().encode(me)))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let info = try JSONDecoder().decode(DeviceInfo.self, from: data)
        return Peer(info: info, host: host, port: port, scheme: scheme)
    }

    /// Essaie https et http en même temps (un serveur http qui reçoit une
    /// poignée de main TLS peut attendre en silence jusqu'au délai), et
    /// garde https quand les deux répondent : le pilotage d'un PC grenOS ne
    /// passe qu'en https.
    func probe(host: String, port: Int, me: DeviceInfo) async -> Peer? {
        async let secure = try? register(host: host, port: port, scheme: "https", me: me)
        async let plain = try? register(host: host, port: port, scheme: "http", me: me)
        if let peer = await secure { return peer }
        return await plain
    }

    enum PrepareResult {
        case accepted(PrepareUploadResponse)
        /// Rien à envoyer de plus (un message texte, déjà lu).
        case finished
    }

    enum SendError: LocalizedError {
        case refused, busy, pinRequired, tooMany, status(Int)

        var errorDescription: String? {
            switch self {
            case .refused: "L'autre appareil a refusé."
            case .busy: "L'autre appareil reçoit déjà quelque chose. Réessaie dans un instant."
            case .pinRequired: "L'autre appareil demande un code PIN : désactive-le dans ses réglages."
            case .tooMany: "Trop de demandes d'un coup. Réessaie dans un instant."
            case let .status(code): "L'autre appareil a répondu une erreur (\(code))."
            }
        }
    }

    func prepareUpload(to peer: Peer, request: PrepareUploadRequest) async throws -> PrepareResult {
        guard let url = peer.baseURL?.appending(path: "prepare-upload") else { throw URLError(.badURL) }
        let (data, response) = try await slow.data(for: Client.post(url, json: JSONEncoder().encode(request)))
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch code {
        case 200: return .accepted(try JSONDecoder().decode(PrepareUploadResponse.self, from: data))
        case 204: return .finished
        case 401: throw SendError.pinRequired
        case 403: throw SendError.refused
        case 409: throw SendError.busy
        case 429: throw SendError.tooMany
        default: throw SendError.status(code)
        }
    }

    func upload(to peer: Peer, sessionId: String, fileId: String, token: String, file: URL,
                progress: @escaping (Int64) -> Void) async throws {
        guard var components = peer.baseURL.flatMap({ URLComponents(url: $0.appending(path: "upload"), resolvingAgainstBaseURL: false) })
        else { throw URLError(.badURL) }
        components.queryItems = [
            URLQueryItem(name: "sessionId", value: sessionId),
            URLQueryItem(name: "fileId", value: fileId),
            URLQueryItem(name: "token", value: token),
        ]
        guard let url = components.url else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        let (_, response) = try await slow.upload(for: request, fromFile: file, delegate: UploadProgress(progress))
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 || code == 204 else { throw SendError.status(code) }
    }

    func cancel(peer: Peer, sessionId: String) async {
        guard var components = peer.baseURL.flatMap({ URLComponents(url: $0.appending(path: "cancel"), resolvingAgainstBaseURL: false) })
        else { return }
        components.queryItems = [URLQueryItem(name: "sessionId", value: sessionId)]
        guard let url = components.url else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        _ = try? await quick.data(for: request)
    }
}

/// Les octets partis, au fil de l'envoi.
private final class UploadProgress: NSObject, URLSessionTaskDelegate {
    let onProgress: (Int64) -> Void
    init(_ onProgress: @escaping (Int64) -> Void) { self.onProgress = onProgress }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        onProgress(totalBytesSent)
    }
}
