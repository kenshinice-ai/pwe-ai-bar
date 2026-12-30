import SwiftUI

/// What the panel is showing. The trophy page was a window of its own until 1.9.0: 120 points
/// wider, on another ground, and left behind the other windows as soon as one was clicked.
enum PanelPage { case quota, trophy, share }

@MainActor
final class PanelRoute: ObservableObject {
    @Published var page: PanelPage
    init(_ page: PanelPage = .quota) { self.page = page }
}

/// The panel and the pages it turns to, in one place and at one width.
///
/// Turning a page does not move. The popover changes height with it, and content sliding inside a
/// window that is itself changing size is two motions about one thing.
struct PanelRoot: View {
    let quota: PanelView
    @ObservedObject var store: Store
    @ObservedObject var route: PanelRoute
    @ObservedObject var prefs = Prefs.shared
    var usableHeight: () -> CGFloat? = { nil }
    var onHeight: (PanelPage, CGFloat) -> Void = { _, _ in }
    /// The range or the price changed, so the figures have to be worked out again.
    var onChange: () -> Void = {}
    var onSave: (ShareExport.Kind, Data) -> Void = { _, _ in }
    var redactProjects = false

    var body: some View {
        switch route.page {
        case .quota:
            quota
        case .trophy:
            TrophyView(trophy: store.snapshot.trophy, prefs: prefs, ready: store.snapshot.logsRead,
                       onRangeChange: { _ in onChange() }, onPriceChange: onChange,
                       onBack: { route.page = .quota }, onShare: { route.page = .share },
                       usableHeight: usableHeight, onHeight: { onHeight(.trophy, $0) },
                       redactProjects: redactProjects)
        case .share:
            ShareView(trophy: store.snapshot.trophy, prefs: prefs,
                      onBack: { route.page = .trophy }, onSave: onSave,
                      usableHeight: usableHeight, onHeight: { onHeight(.share, $0) })
        }
    }
}

/// A page the panel turns to: a way back and a title, what it holds, and what it is for at the
/// bottom. The ends stay put and the middle scrolls, and only when the screen is too short.
struct PanelPageFrame<Middle: View, Footer: View>: View {
    let title: String
    let backTo: String
    var onBack: () -> Void
    var usableHeight: () -> CGFloat?
    var onHeight: (CGFloat) -> Void
    @ViewBuilder var middle: Middle
    @ViewBuilder var footer: Footer

    @State private var middleHeight: CGFloat = 0
    @State private var chromeHeight: CGFloat = 0

    private var desiredHeight: CGFloat? {
        guard chromeHeight > 0, middleHeight > 0 else { return nil }
        return min(chromeHeight + 2 + middleHeight, PanelView.ceiling(usableHeight: usableHeight()))
    }

    var body: some View {
        VStack(spacing: 0) {
            header.measuring(ChromeHeight.self)
            Theme.hairline.frame(height: 1)
            scroller
            Theme.hairline.frame(height: 1)
            footer.measuring(ChromeHeight.self)
        }
        .frame(width: Theme.panelWidth)
        .frame(height: desiredHeight)
        .background(Theme.surface)
        .onPreferenceChange(MiddleHeight.self) { middleHeight = $0 }
        .onPreferenceChange(ChromeHeight.self) { chromeHeight = $0 }
        .onChange(of: desiredHeight) { if let h = $0 { onHeight(h) } }
        .onAppear { if let h = desiredHeight { onHeight(h) } }
    }

    private var header: some View {
        Button(action: onBack) {
            HStack(spacing: Theme.s1) {
                Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.text2)
                Text(title).font(Theme.wordmark(15)).foregroundStyle(Theme.text)
            }
            .frame(minHeight: 28).contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .keyboardShortcut("[", modifiers: .command)
        .help(backTo)
        .accessibilityLabel("\(backTo), \(title)")
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Theme.s3).padding(.vertical, 5)
    }

    private var scroller: some View {
        let content = ScrollView { middle.measuring(MiddleHeight.self) }
        if #available(macOS 14.0, *) { return AnyView(content.scrollBounceBehavior(.basedOnSize)) }
        return AnyView(content)
    }
}
