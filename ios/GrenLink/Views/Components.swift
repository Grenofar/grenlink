import SwiftUI

/// Le cercle qui « écoute » au milieu de l'écran Recevoir.
struct RadarView: View {
    var active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    var body: some View {
        ZStack {
            ForEach(0..<3) { i in
                Circle()
                    .stroke(GL.primary.opacity(0.35 - Double(i) * 0.09), lineWidth: 2)
                    .frame(width: 120 + CGFloat(i) * 56, height: 120 + CGFloat(i) * 56)
                    .scaleEffect(pulse && active ? 1.06 : 0.94)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 1.6).repeatForever().delay(Double(i) * 0.25), value: pulse)
            }
            Image(systemName: "arrow.up.arrow.down")
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 104, height: 104)
                .background(LinearGradient(colors: [GL.primary, GL.blue], startPoint: .bottomLeading, endPoint: .topTrailing), in: Circle())
                .shadow(color: GL.primary.opacity(0.35), radius: 18, y: 8)
                .opacity(active ? 1 : 0.5)
        }
        .frame(height: 250)
        .onAppear { pulse = true }
        .accessibilityHidden(true)
    }
}

/// Une case de la sélection : Fichiers, Photos, Texte, Coller.
struct SelectionTile: View {
    let symbol: String
    let title: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(GL.primary)
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, minHeight: 78)
        .glassPlain(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

/// L'icône ronde d'un appareil ou d'un fichier.
struct RoundIcon: View {
    let symbol: String
    var color: Color = GL.primary
    var size: CGFloat = 44

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.42, weight: .medium))
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .background(color.opacity(0.14), in: Circle())
    }
}

struct PeerRow: View {
    let peer: Peer
    var enabled: Bool

    var body: some View {
        HStack(spacing: 14) {
            RoundIcon(symbol: peer.symbol)
            VStack(alignment: .leading, spacing: 2) {
                Text(peer.info.alias)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(peer.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "paperplane.fill")
                .foregroundStyle(enabled ? GL.primary : Color.secondary.opacity(0.5))
        }
        .glCard(padding: 14)
        .contentShape(Rectangle())
    }
}

struct ReceivedRow: View {
    let item: ReceivedItem

    var body: some View {
        HStack(spacing: 14) {
            RoundIcon(symbol: item.symbol, color: item.text != nil ? GL.blue : GL.primary, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.text ?? item.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(item.text != nil ? 2 : 1)
                    .truncationMode(.middle)
                Text(details)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    private var details: String {
        var parts = ["de \(item.sender)"]
        if item.text == nil { parts.append(item.size.taille) }
        parts.append(item.date.formatted(.relative(presentation: .named)))
        return parts.joined(separator: " · ")
    }
}

/// Un en-tête de section, à gauche, avec un bouton éventuel à droite.
struct SectionHeader<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack {
            Text(title).font(.headline)
            Spacer()
            trailing
        }
        .padding(.horizontal, 4)
    }
}

extension SectionHeader where Trailing == EmptyView {
    init(title: String) {
        self.title = title
        self.trailing = EmptyView()
    }
}
