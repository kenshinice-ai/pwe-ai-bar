import Foundation
import os
#if PWEBAR_SPARKLE
import Sparkle
#endif

/// Updates with Sparkle (from 1.7.0; `07 TOOLS/AUTO-UPDATE.md`).
///
/// A menu-bar app is installed once and then forgotten, which makes it exactly the kind of thing
/// that keeps a fixed bug for months. Until 1.6.8 this app only said a newer version existed
/// (UpdateCheck, a POST to `/app/check`) and left the installing to its reader. That is too slow
/// here: the app reads other companies' usage endpoints, one change on their side stops a number,
/// and a reminder leaves most copies on the broken build.
///
/// Sparkle reads `SUFeedURL` and `SUPublicEDKey` from Info.plist (`scripts/build-app.sh`),
/// requires a signed feed, and installs only an archive whose EdDSA signature matches the key and
/// whose code signature has this app's team. What a check sends is in `UpdateFeed`.
///
/// **Off until the reader turns it on**, as the reminder was: `SUEnableAutomaticChecks` is false
/// in Info.plist, so Sparkle never asks by itself, and the switch (the panel's one-line question,
/// then Settings) is the only way in. `Prefs.updateChecks` stays the record of that answer,
/// because it has the third state Sparkle's own key lacks: nobody has been asked yet. With the
/// switch on, a new version downloads by itself and installs when the app quits
/// (`SUAutomaticallyUpdate`). "Check for Updates…" is its own consent for one check.
///
/// A scheduled check never takes the focus: this app has nothing in front. Sparkle's "gentle
/// reminder" hands the found version to `pending`; the panel, Settings and the status item's
/// menu show it, and choosing it opens Sparkle's window.
///
/// The app links Sparkle only when `scripts/build-app.sh` builds it (compile condition
/// PWEBAR_SPARKLE, framework from `07 TOOLS/sparkle-deps.sh`). `swift test` and CI build without
/// it, and there this type is a stub that never checks. `--selfcheck` refuses a release app
/// carrying the stub.
@MainActor
final class Updater: NSObject, ObservableObject {
    static let shared = Updater()

    /// A version a scheduled check found and the reader has not looked at yet.
    @Published private(set) var pending: String?

    /// Whether a found version downloads and installs by itself. False only for someone whose
    /// switch came over from the reminder: they agreed to checks, not to installs.
    @Published private(set) var installsByItself = true

    private static let log = Logger(subsystem: "com.paradiseproduction.pweaibar", category: "updates")

    #if PWEBAR_SPARKLE
    private var updater: SPUUpdater?
    #endif

    /// This build has the updater in it.
    nonisolated static var isBuilt: Bool {
        #if PWEBAR_SPARKLE
        return true
        #else
        return false
        #endif
    }

    /// Starts Sparkle once, after the interface exists, and brings it into line with the answer
    /// the reader gave (`Prefs.updateChecks`; nil is "not asked yet", which is off).
    func start(consent: Bool?, defaults: UserDefaults = .standard) {
        #if PWEBAR_SPARKLE
        guard updater == nil else { return }
        let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main,
                                 userDriver: SPUStandardUserDriver(hostBundle: .main, delegate: self),
                                 delegate: self)
        // Before `start`, so Sparkle's first cycle already sees the answer.
        let plan = UpdateFeed.plan(consent: consent,
                                   sparkleKnows: defaults.object(forKey: UpdateFeed.sparkleChecksKey) != nil)
        if updater.automaticallyChecksForUpdates != plan.checks {
            updater.automaticallyChecksForUpdates = plan.checks
        }
        if let installs = plan.installs { updater.automaticallyDownloadsUpdates = installs }
        do {
            try updater.start()
        } catch {
            Self.log.error("did not start: \((error as NSError).domain, privacy: .public) \((error as NSError).code)")
            return
        }
        self.updater = updater
        installsByItself = updater.automaticallyDownloadsUpdates
        Self.log.info("started, checks=\(plan.checks) installs=\(updater.automaticallyDownloadsUpdates)")
        #endif
    }

    /// Sparkle is running in this process: there is something for a "check now" to ask.
    var isRunning: Bool {
        #if PWEBAR_SPARKLE
        return updater != nil
        #else
        return false
        #endif
    }

    /// The switch. Turning it on is agreeing to its own words, download and install, so it also
    /// ends the reminder-only state of a switch that came over from 1.6.x.
    func setAutomatic(_ on: Bool) {
        #if PWEBAR_SPARKLE
        guard let updater else { return }
        updater.automaticallyChecksForUpdates = on
        if on { updater.automaticallyDownloadsUpdates = true }
        installsByItself = updater.automaticallyDownloadsUpdates
        if !on { pending = nil }
        Self.log.info("switch: checks=\(on)")
        #endif
    }

    /// "Check for Updates…", or the found version wherever it is shown: Sparkle's window, now.
    func checkNow() {
        #if PWEBAR_SPARKLE
        Self.log.info("check asked for")
        updater?.checkForUpdates()
        #endif
    }

    /// "Later" on the panel's strip. Sparkle will say so again on a later check.
    func later() { pending = nil }

    fileprivate func setPending(_ version: String?) {
        guard pending != version else { return }
        pending = version
    }

    #if PWEBAR_SPARKLE
    /// Sparkle's own window has a tick box for this, so the value can change behind the page.
    fileprivate func readInstalls() {
        guard let updater, installsByItself != updater.automaticallyDownloadsUpdates else { return }
        installsByItself = updater.automaticallyDownloadsUpdates
    }
    #endif
}

/// Where updates come from, and what the 1.1.6–1.6.8 switch becomes.
///
/// A check is one GET for the feed, and a found version is one GET for its image. Measured on
/// 2026-11-28 with `scripts/update-test.sh`, which writes down every header: User-Agent
/// `PWE AI Bar/<version> Sparkle/2.9.6`, the system's Accept-Language (`en-AU,en;q=0.9` on the
/// test Mac), and Accept, Accept-Encoding, Connection and Host. No query: system profiling is off
/// (`SUEnableSystemProfiling`). The settings note is written from that list; measure again
/// before changing either. The same switch covers the price table (`PriceFeed`), one more GET a day. The reminder it replaces sent product, version and macOS version in a
/// POST body; the macOS version is no longer sent. `/app/check` stays on the site for copies not
/// yet updated.
enum UpdateFeed {
    static let url = URL(string: "https://pwestudio.site/updates/aibar.xml")!

    /// Sparkle's own record of the switch, in this app's defaults.
    static let sparkleChecksKey = "SUEnableAutomaticChecks"

    /// Testing another feed: `PWE_UPDATE_FEED=<url>`, the same variable in every PWE app. Only
    /// https, or plain http on this Mac. It cannot install anyone else's archive: the EdDSA key
    /// and the team still decide.
    static func override(environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        guard let value = environment["PWE_UPDATE_FEED"]?.trimmingCharacters(in: .whitespaces),
              let url = URL(string: value), let scheme = url.scheme?.lowercased(),
              scheme == "https" || (scheme == "http" && ["127.0.0.1", "localhost"].contains(url.host ?? ""))
        else { return nil }
        return value
    }

    /// What Sparkle is told at launch.
    ///
    /// `checks` follows the reader's answer every time. `installs` is set once, on the launch
    /// where Sparkle has no record of its own yet and the answer was already yes: that yes was
    /// given to "tell me when there is a new version", so the new version is shown, not
    /// installed, and Sparkle's window offers "automatically download and install" from there.
    /// Everyone else gets nil, which leaves Sparkle's value alone: Info.plist's default, or
    /// whatever the reader chose since.
    static func plan(consent: Bool?, sparkleKnows: Bool) -> (checks: Bool, installs: Bool?) {
        let on = consent == true
        return (on, on && !sparkleKnows ? false : nil)
    }
}

#if PWEBAR_SPARKLE
extension Updater: SPUUpdaterDelegate {
    nonisolated func feedURLString(for updater: SPUUpdater) -> String? {
        UpdateFeed.override()
    }

    nonisolated func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        Self.log.info("found \(item.displayVersionString, privacy: .public) (\(item.versionString, privacy: .public))")
    }

    nonisolated func updaterDidNotFindUpdate(_ updater: SPUUpdater) {
        Self.log.info("none newer")
    }

    nonisolated func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                             immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        Self.log.info("downloaded \(item.displayVersionString, privacy: .public); installs on quit")
        // Sparkle keeps the job: it installs at quit, and reminds after a week without one.
        return false
    }

    nonisolated func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        // Offline, a proxy, a feed that is not signed: logged, never shown for a scheduled check.
        Self.log.info("stopped: \((error as NSError).domain, privacy: .public) \((error as NSError).code)")
    }

    nonisolated func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck,
                             error: Error?) {
        Task { @MainActor in Updater.shared.readInstalls() }
    }
}

extension Updater: SPUStandardUserDriverDelegate {
    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        // Sparkle shows its window itself only when the reader is already looking at this app.
        immediateFocus
    }

    nonisolated func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        guard !handleShowingUpdate, !state.userInitiated else { return }
        let version = update.displayVersionString
        Task { @MainActor in Updater.shared.setPending(version) }
    }

    nonisolated func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        Task { @MainActor in Updater.shared.setPending(nil) }
    }

    nonisolated func standardUserDriverWillFinishUpdateSession() {
        Task { @MainActor in
            Updater.shared.setPending(nil)
            Updater.shared.readInstalls()
        }
    }
}
#endif
