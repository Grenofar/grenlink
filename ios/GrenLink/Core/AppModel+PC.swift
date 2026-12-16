import Foundation
import UIKit

/// Les PC grenOS appairés : appairer, réveiller, endormir, verrouiller.
extension AppModel {
    func savePCs() {
        if let data = try? JSONEncoder().encode(pcs) { Keychain.save(data, account: "pcs") }
    }

    /// Vrai si le PC a répondu à la dernière recherche.
    func isOnline(_ pc: PairedPC) -> Bool {
        peers.contains { $0.id == pc.fingerprint }
    }

    func isPaired(_ peer: Peer) -> Bool {
        pcs.contains { $0.fingerprint == peer.id }
    }

    /// Un PC grenOS trouvé sur le Wi-Fi (et pas encore appairé).
    var unpairedGrenOS: [Peer] {
        peers.filter { $0.info.deviceModel == "grenOS" && !isPaired($0) }
    }

    /// Appairer avec le code affiché sur le PC ; renvoie une erreur à montrer.
    func pair(_ peer: Peer, code: String) async -> String? {
        do {
            let state = try await GrenOSClient.pair(host: peer.host, port: peer.port, code: code, me: me())
            guard let jeton = state.jeton else { return "Le PC n'a pas donné de jeton." }
            let pc = PairedPC(fingerprint: peer.id, nom: state.nom, jeton: jeton, mac: state.mac, wifi: state.wifi,
                              reveil: state.reveil, claude: state.claude, claudeMode: state.claudeMode,
                              host: peer.host, port: peer.port)
            pcs.removeAll { $0.fingerprint == pc.fingerprint }
            pcs.append(pc)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            return nil
        } catch {
            return AppModel.describe(error)
        }
    }

    func forget(_ pc: PairedPC) {
        pcs.removeAll { $0.id == pc.id }
    }

    /// Relit l'état du PC (réveil, Claude) s'il répond.
    func refresh(_ pc: PairedPC) async {
        guard let state = try? await GrenOSClient.state(pc), let i = pcs.firstIndex(where: { $0.id == pc.id }) else { return }
        pcs[i].nom = state.nom
        if !state.mac.isEmpty { pcs[i].mac = state.mac }
        pcs[i].wifi = state.wifi
        pcs[i].reveil = state.reveil
        pcs[i].claude = state.claude
        pcs[i].claudeMode = state.claudeMode
    }

    func refreshAllPCs() async {
        for pc in pcs where isOnline(pc) { await refresh(pc) }
    }

    /// Envoie le signal de réveil, puis guette le PC pendant une minute.
    func wake(_ pc: PairedPC) async -> String {
        let sent = await WakeOnLAN.send(mac: pc.mac, lastHost: pc.host)
        guard sent > 0 else { return "Le signal n'a pas pu partir : vérifie que tu es sur le Wi-Fi de la maison." }
        for _ in 0..<20 {
            try? await Task.sleep(for: .seconds(3))
            if let peer = await Client.shared.probe(host: pc.host, port: pc.port, me: me()), peer.id == pc.fingerprint {
                add(peer: peer)
                return "\(pc.nom) est réveillé."
            }
        }
        return "Signal envoyé. Le PC n'a pas encore répondu : s'il ne se réveille pas, active « Wake on LAN » dans le BIOS, ou branche-le en Ethernet."
    }

    func add(peer: Peer) {
        if !peers.contains(where: { $0.id == peer.id }) { peers.append(peer) }
    }

    /// Veille ou verrouillage ; renvoie une erreur à montrer.
    func command(_ pc: PairedPC, _ path: String) async -> String? {
        do {
            try await GrenOSClient.action(pc, path)
            if path == "veille" {
                try? await Task.sleep(for: .seconds(2))
                peers.removeAll { $0.id == pc.fingerprint }
            }
            return nil
        } catch {
            return AppModel.describe(error)
        }
    }
}
