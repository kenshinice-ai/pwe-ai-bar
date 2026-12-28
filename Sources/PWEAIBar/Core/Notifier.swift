import AppKit
import UserNotifications

/// Delivers what the rule engine decided to say, to whichever surface the user picked.
///
/// Three placements, and they are not the same message at different volumes. The menu bar is
/// ambient — it changes and waits to be noticed. The notch is unmissable, so it is reserved for
/// things that are actually waiting on you. Notification Center is the one that survives you
/// being in another Space, and the only one that can carry buttons.
@MainActor
final class Notifier: NSObject, ObservableObject, UNUserNotificationCenterDelegate {

    static let shared = Notifier()
    var onOpen: ((Provider) -> Void)?

    private var authorizationTask: Task<Permission, Never>?
    private var refusedAt: Date?
    /// True once the OS has actually said no. The panel says so, because an alert that cannot
    /// be delivered anywhere still has to reach the person somehow.
    @Published private(set) var systemChannelRefused = false
    private var auxiliaryAttempts: [String: Date] = [:]

    /// Refused is not the same as failed. Notification permission is asked for the first time we
    /// actually have something to say — not at launch, when the app has not yet shown anyone that
    /// it is worth trusting — and once someone has said no, asking again is not on the table.
    enum Permission { case granted, refused, unavailable }

    private func ensureAuthorised() async -> Permission {
        if let refused = refusedAt, Date().timeIntervalSince(refused) < 3600 { return .refused }
        if let task = authorizationTask { return await task.value }
        let task = Task { @MainActor () -> Permission in
            let center = UNUserNotificationCenter.current()
            let settings = await center.notificationSettings()
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral: return .granted
            case .denied: return .refused
            default:
                do {
                    // A thrown error is not an answer. Treating it as one is how an alert gets
                    // marked delivered and silently dropped, which is worse than never firing.
                    return try await center.requestAuthorization(options: [.alert, .sound])
                        ? .granted : .refused
                } catch {
                    return .unavailable
                }
            }
        }
        authorizationTask = task
        let result = await task.value
        authorizationTask = nil
        if result == .refused { refusedAt = Date() }
        systemChannelRefused = result == .refused
        return result
    }

    func start() {
        let c = UNUserNotificationCenter.current()
        c.delegate = self
        c.setNotificationCategories([
            UNNotificationCategory(identifier: "attention",
                                   actions: [UNNotificationAction(identifier: "open",
                                                                  title: L("panel.goLook", "Take a look ›"),
                                                                  options: [.foreground])],
                                   intentIdentifiers: [])
        ])
    }

    /// Returning false leaves the alert queued. A stable identifier makes retries idempotent.
    func deliver(_ a: RuleEngine.Alert) async -> Bool {
        let p = Prefs.shared
        // These surfaces remain independent of Notification Center permission. Retrying the
        // OS delivery must not repeatedly flash the notch.
        auxiliaryAttempts = auxiliaryAttempts.filter { Date().timeIntervalSince($0.value) < 86400 }
        if auxiliaryAttempts[a.id] == nil {
            auxiliaryAttempts[a.id] = Date()
            if p.placement == .notch, Prefs.hasNotch, a.kind == .waiting {
                NotchWindow.shared.flash(title: a.title, body: a.body)
            }
        }
        // Asked for the menu bar alone: it has changed already. Taken as delivered, and nobody is
        // asked for a permission this choice does not need.
        guard p.placement.notifies else { return true }
        switch await ensureAuthorised() {
        case .granted: break
        // Nothing will ever accept this one. Keeping it queued for a day of one-minute retries
        // buys nothing; the notch, and the phone if they are away, are what this person actually gets.
        case .refused: return true
        case .unavailable: return false
        }
        let n = UNMutableNotificationContent()
        n.title = a.title; n.body = a.body
        n.categoryIdentifier = a.kind == .waiting ? "attention" : ""
        n.userInfo = ["provider": a.provider.rawValue]
        if p.sound && a.urgent { n.sound = .default }
        do {
            try await UNUserNotificationCenter.current().add(
                UNNotificationRequest(identifier: a.id, content: n, trigger: nil))
        } catch { return false }
        return true
    }

    /// Prints what the notification system actually thinks, then tries one real delivery.
    func diagnose() async {
        let center = UNUserNotificationCenter.current()
        start()
        let before = await center.notificationSettings()
        print("授权状态   \(Self.word(before.authorizationStatus))")
        print("提醒样式   \(before.alertStyle.rawValue)   通知中心 \(before.notificationCenterSetting.rawValue)")
        if before.authorizationStatus == .notDetermined {
            do {
                let granted = try await center.requestAuthorization(options: [.alert, .sound])
                print("请求授权   \(granted ? "同意" : "拒绝")")
            } catch {
                print("请求授权   抛错：\(error.localizedDescription)")
                print("           这不是拒绝。当成拒绝处理会让提醒被静静丢掉。")
            }
        }
        let after = await center.notificationSettings()
        print("现在状态   \(Self.word(after.authorizationStatus))")
        let content = UNMutableNotificationContent()
        content.title = L("notify.selfCheck.title", "PWE AI Bar self-check")
        content.body = L("notify.selfCheck.body", "If you can see this, the notification path works.")
        do {
            try await center.add(UNNotificationRequest(identifier: "pwe-selftest",
                                                       content: content, trigger: nil))
            print("投递测试   系统已接受")
        } catch {
            print("投递测试   失败：\(error.localizedDescription)")
        }
    }

    static func word(_ status: UNAuthorizationStatus) -> String {
        switch status {
        case .authorized: return L("auth.granted", "granted")
        case .denied: return L("auth.denied", "denied")
        case .notDetermined: return L("auth.notAsked", "not asked yet")
        case .provisional: return L("auth.provisional", "provisional")
        case .ephemeral: return L("auth.ephemeral", "ephemeral")
        @unknown default: return String(format: L("auth.unknown", "unknown (%d)"), status.rawValue)
        }
    }

    /// A POST to whatever endpoint the user configured — ntfy, Bark, a webhook. No account of
    /// ours, no service in the middle, and nothing is sent unless they typed a URL in.
    func push(_ a: RuleEngine.Alert) {
        guard let r = Self.pushRequest(Prefs.shared.pushURL, title: a.title, body: a.body,
                                       urgent: a.urgent) else { return }
        URLSession.shared.dataTask(with: r).resume()
    }

    /// What came of a push sent from Settings. The real ones go out while nobody is at the Mac, so
    /// a wrong address used to be found out by an alert that never arrived.
    enum PushTest: Equatable {
        case sent, notAnAddress, notSecure, refused(Int), unreachable(String)

        var text: String {
            switch self {
            case .sent:
                return L("push.test.sent", "The server took it. If your phone stays quiet, check the "
                         + "topic or key at the end of the address.")
            case .notAnAddress:
                return L("push.test.notAnAddress", "That is not a web address, so nothing was sent.")
            case .notSecure:
                return L("push.test.notSecure", "Only https:// addresses work: over plain http, anybody on "
                         + "the network could read it. A server of your own needs a certificate.")
            case .refused(let code):
                return String(format: L("push.test.refused", "The server refused it (HTTP %d)."), code)
            case .unreachable(let why):
                return String(format: L("push.test.unreachable", "Not sent: %@"), why)
            }
        }
    }

    nonisolated static func testPush(_ raw: String, session: URLSession = .shared) async -> PushTest {
        guard let r = pushRequest(raw, title: L("push.test.title", "Test from PWE AI Bar"),
                                  body: L("push.test.body", "Pushes from this Mac arrive here."),
                                  urgent: false) else {
            let scheme = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines))?.scheme
            return scheme?.lowercased() == "http" ? .notSecure : .notAnAddress
        }
        do {
            let (_, response) = try await session.data(for: r)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            return (200..<300).contains(code) ? .sent : .refused(code)
        } catch { return .unreachable(error.localizedDescription) }
    }

    /// The request for one alert. ntfy (and any plain webhook) takes the text as the body with
    /// the title in a header. Bark does not: a text body with no JSON arrives as an empty push,
    /// so the settings field that says "ntfy / Bark URL" silently did half of what it said. Bark
    /// gets its own JSON — recognised by its public host, or a `/bark` path on a self-hosted one.
    nonisolated static func pushRequest(_ raw: String, title: String, body: String,
                                        urgent: Bool) -> URLRequest? {
        guard let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased() else { return nil }
        var r = URLRequest(url: url)
        r.httpMethod = "POST"
        r.timeoutInterval = 10
        let bark = host == "api.day.app" || host.hasSuffix(".day.app")
            || url.path.lowercased().hasPrefix("/bark")
        if bark {
            r.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            var payload: [String: Any] = ["title": title, "body": body, "group": "PWE AI Bar"]
            if urgent { payload["level"] = "timeSensitive" }
            r.httpBody = try? JSONSerialization.data(withJSONObject: payload)
        } else {
            r.setValue("PWE AI Bar", forHTTPHeaderField: "X-Title")
            r.setValue(urgent ? "high" : "default", forHTTPHeaderField: "X-Priority")
            r.httpBody = "\(title) — \(body)".data(using: .utf8)
        }
        return r
    }

    nonisolated func userNotificationCenter(_ c: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        let raw = response.notification.request.content.userInfo["provider"] as? String
        await MainActor.run {
            self.onOpen?(Provider(rawValue: raw ?? "") ?? .claude)
        }
    }

    nonisolated func userNotificationCenter(_ c: UNUserNotificationCenter,
                                            willPresent n: UNNotification) async
        -> UNNotificationPresentationOptions { [.banner, .sound] }
}
