import Foundation
import UniformTypeIdentifiers

/// Le protocole parlé sur le Wi-Fi : le protocole ouvert LocalSend v2 (REST sur
/// le port 53317). GrenLink parle donc avec grenOS et avec tous les appareils
/// qui suivent ce protocole, quel que soit leur système.
enum Wire {
    static let port: UInt16 = 53317
    static let version = "2.1"
    static let base = "/api/localsend/v2"
}

/// Qui on est, tel qu'on se présente aux autres appareils.
struct DeviceInfo: Codable, Hashable {
    var alias: String
    var version: String?
    var deviceModel: String?
    var deviceType: String?
    var fingerprint: String
    var port: Int?
    var `protocol`: String?
    var download: Bool?
}

/// Un fichier annoncé avant l'envoi.
struct FileDTO: Codable, Hashable {
    var id: String
    var fileName: String
    var size: Int64
    var fileType: String
    var sha256: String?
    /// Pour un message texte : le texte lui-même.
    var preview: String?
}

struct PrepareUploadRequest: Codable {
    var info: DeviceInfo
    var files: [String: FileDTO]
}

struct PrepareUploadResponse: Codable {
    var sessionId: String
    var files: [String: String]
}

/// Un appareil trouvé sur le Wi-Fi.
struct Peer: Identifiable, Hashable, Codable {
    var info: DeviceInfo
    var host: String
    var port: Int
    var scheme: String

    var id: String { info.fingerprint }

    var baseURL: URL? { URL(string: "\(scheme)://\(host):\(port)\(Wire.base)") }

    /// Le symbole SF qui représente l'appareil.
    var symbol: String {
        switch info.deviceType ?? "" {
        case "mobile":
            let model = (info.deviceModel ?? "").lowercased()
            return model.contains("ipad") || model.contains("tablet") ? "ipad" : "iphone"
        case "web": return "globe"
        case "headless", "server": return "server.rack"
        default:
            let model = (info.deviceModel ?? "").lowercased()
            if model.contains("grenos") || model.contains("linux") { return "desktopcomputer" }
            return model.contains("mac") ? "laptopcomputer" : "desktopcomputer"
        }
    }

    var subtitle: String {
        [info.deviceModel, host].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

extension Int64 {
    /// « 3,2 Mo », comme dans l'app Fichiers.
    var taille: String { ByteCountFormatter.string(fromByteCount: self, countStyle: .file) }
}

enum MIME {
    static func type(forFileName name: String) -> String {
        let ext = (name as NSString).pathExtension.lowercased()
        if let t = UTTypeLookup.mime(ext) { return t }
        return "application/octet-stream"
    }
}

enum UTTypeLookup {
    static func mime(_ ext: String) -> String? {
        guard !ext.isEmpty else { return nil }
        return UTType(filenameExtension: ext)?.preferredMIMEType
    }

    static func symbol(forFileName name: String) -> String {
        let ext = (name as NSString).pathExtension.lowercased()
        guard let t = UTType(filenameExtension: ext) else { return "doc" }
        if t.conforms(to: .image) { return "photo" }
        if t.conforms(to: .movie) || t.conforms(to: .video) { return "film" }
        if t.conforms(to: .audio) { return "music.note" }
        if t.conforms(to: .pdf) { return "doc.richtext" }
        if t.conforms(to: .archive) { return "doc.zipper" }
        if t.conforms(to: .text) { return "doc.text" }
        return "doc"
    }
}
