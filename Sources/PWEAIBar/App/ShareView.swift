import AppKit
import SwiftUI

/// The card as it will be sent, and the four ways to send it.
struct ShareView: View {
    let trophy: Trophy
    @ObservedObject var prefs = Prefs.shared
    var onBack: () -> Void = {}
    var onSave: (ShareExport.Kind, Data) -> Void = { _, _ in }
    var usableHeight: () -> CGFloat? = { nil }
    var onHeight: (CGFloat) -> Void = { _ in }

    @State private var copied = false
    @State private var failed = false
    @State private var anchor = Anchor()
    @Environment(\.openURL) private var openURL

    private static let support = URL(string: "https://pwestudio.site/support")!
    private static let previewWidth: CGFloat = 288

    private var card: ShareCard { ShareCard(trophy: trophy, showAmounts: prefs.shareAmounts) }

    var body: some View {
        PanelPageFrame(title: L("share.title", "Share"), backTo: L("share.back", "Back to Trophy"),
                       onBack: onBack, usableHeight: usableHeight, onHeight: onHeight) {
            VStack(spacing: Theme.s3) {
                preview
                Toggle(isOn: $prefs.shareAmounts) {
                    Text(L("share.amounts", "Show dollar amounts")).font(Theme.sans(12)).foregroundStyle(Theme.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch).controlSize(.small).tint(Theme.accent)
                actions
                if failed {
                    Text(L("share.failed", "The picture could not be made. Try again."))
                        .font(Theme.sans(11)).foregroundStyle(Theme.health(.hot, dark: false))
                }
            }
            .frame(width: Self.previewWidth)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity)
        } footer: {
            thanks
        }
    }

    private var preview: some View {
        let scale = Self.previewWidth / ShareCard.size.width
        return card
            .scaleEffect(scale)
            .frame(width: Self.previewWidth, height: ShareCard.size.height * scale)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.hairline))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(String(format: L("share.preview.a11y", "The card: %@ %@"),
                                       card.headline.figure, card.headline.line))
    }

    private var actions: some View {
        HStack(spacing: Theme.s2) {
            action(copied ? L("share.copied", "Copied") : L("share.copy", "Copy"),
                   copied ? "checkmark" : "doc.on.doc") {
                copied = ShareExport.copy(card); failed = !copied
                guard copied else { return }
                Task { try? await Task.sleep(nanoseconds: 1_600_000_000); copied = false }
            }
            ForEach(ShareExport.Kind.allCases, id: \.self) { kind in
                action(kind.name, kind == .jpeg ? "photo" : "doc.richtext") {
                    guard let data = ShareExport.data(kind, card) else { failed = true; return }
                    failed = false
                    onSave(kind, data)
                }
                .accessibilityLabel(String(format: L("share.saveAs", "Save as %@"), kind.name))
            }
            action(L("share.more", "More…"), "square.and.arrow.up") {
                guard let url = ShareExport.temporaryFile(card), let view = anchor.view else { failed = true; return }
                failed = false
                NSSharingServicePicker(items: [url]).show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
            }
            .background(AnchorView(anchor: anchor))
        }
    }

    private func action(_ title: String, _ symbol: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            VStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 14)).frame(height: 17)
                Text(title).font(Theme.sans(11)).lineLimit(1)
            }
            .foregroundStyle(Theme.text)
            .frame(maxWidth: .infinity).frame(height: 50)
            .background(Theme.sunk, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
    }

    /// The only place in the panel that mentions support, and somebody has to come here to see it:
    /// the moment they have just been shown what the app was worth to them.
    private var thanks: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(L("share.thanks", "The app is free. Passing it on is a thank-you already."))
                .font(Theme.sans(11)).foregroundStyle(Theme.text2)
                .fixedSize(horizontal: false, vertical: true)
            Button { openURL(Self.support) } label: {
                Text(L("share.coffee", "Or buy me a coffee ›")).font(Theme.sans(11, 500))
                    .foregroundStyle(Theme.accent).frame(minHeight: 20).contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 26).padding(.vertical, 9)
    }

    /// The system's share menu hangs off an AppKit view.
    final class Anchor { weak var view: NSView? }
    private struct AnchorView: NSViewRepresentable {
        let anchor: Anchor
        func makeNSView(context: Context) -> NSView { let v = NSView(); anchor.view = v; return v }
        func updateNSView(_ v: NSView, context: Context) { anchor.view = v }
    }
}
