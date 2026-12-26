import AppKit

/// Tells the user when a newer Ordivo is published. It only reads the public release page of the
/// project on GitHub: no identifier, file name or usage data is sent, and nothing is downloaded
/// or installed by itself. The automatic check can be turned off in the Ordivo menu.
@MainActor
final class UpdateChecker: NSObject, ObservableObject, NSMenuItemValidation {
    static let shared = UpdateChecker()

    struct Release: Equatable {
        let version: String
        let page: URL
    }

    enum Outcome: Equatable {
        case available(Release)
        case upToDate
        case failed
    }

    enum Notice: Equatable {
        case available(Release)
        case message(String)
    }

    nonisolated static let endpoint = URL(string: "https://api.github.com/repos/csmunozgonzalez/ordivo/releases/latest")!
    nonisolated static let releasesPage = URL(string: "https://github.com/csmunozgonzalez/ordivo/releases/latest")!
    nonisolated static let automaticKey = "updates.automatic"
    nonisolated static let lastCheckKey = "updates.lastCheckedAt"
    nonisolated static let interval: TimeInterval = 24 * 60 * 60

    @Published var notice: Notice?
    private var isChecking = false
    private var timer: Timer?

    nonisolated static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.1"
    }

    // MARK: Decisions (no network, covered by Tests/UpdateCheckerWorkflow.swift)

    /// Only plain versions such as "1.2.0" or "v1.2.0"; anything else is not comparable.
    nonisolated static func components(_ raw: String) -> [Int]? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.lowercased().hasPrefix("v") { text.removeFirst() }
        let numbers = text.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard !numbers.isEmpty, numbers.allSatisfy({ ($0 ?? -1) >= 0 }) else { return nil }
        return numbers.compactMap { $0 }
    }

    nonisolated static func isNewer(_ remote: String, than current: String) -> Bool {
        guard let r = components(remote), let c = components(current) else { return false }
        for i in 0..<max(r.count, c.count) {
            let (a, b) = (i < r.count ? r[i] : 0, i < c.count ? c[i] : 0)
            if a != b { return a > b }
        }
        return false
    }

    /// The button never opens anything outside this project's page, whatever the answer says.
    nonisolated static func safePage(_ raw: String?) -> URL {
        guard let raw, let url = URL(string: raw), url.scheme == "https", url.host == "github.com",
              url.path.hasPrefix("/csmunozgonzalez/ordivo/releases/"), !url.path.contains("..") else { return releasesPage }
        return url
    }

    nonisolated static func outcome(from data: Data, current: String) -> Outcome {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = json["tag_name"] as? String, let numbers = components(tag) else { return .failed }
        if json["draft"] as? Bool == true || json["prerelease"] as? Bool == true { return .upToDate }
        guard isNewer(tag, than: current) else { return .upToDate }
        return .available(Release(version: numbers.map(String.init).joined(separator: "."), page: safePage(json["html_url"] as? String)))
    }

    nonisolated static func isDue(_ defaults: UserDefaults, now: Date = Date()) -> Bool {
        guard defaults.object(forKey: automaticKey) as? Bool ?? true else { return false }
        let elapsed = now.timeIntervalSince1970 - defaults.double(forKey: lastCheckKey)
        return elapsed >= interval || elapsed < 0
    }

    // MARK: Checks

    /// Ordivo stays open in the menu bar for days, so it looks again while running.
    func startAutomaticChecks() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 6 * 60 * 60, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.check(userInitiated: false) }
        }
        Task { await check(userInitiated: false) }
    }

    func check(userInitiated: Bool) async {
        guard !isChecking, userInitiated || Self.isDue(.standard) else { return }
        isChecking = true
        defer { isChecking = false }

        let result = await Self.fetch()
        if result != .failed { UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.lastCheckKey) }
        switch result {
        case .available(let release):
            notice = .available(release)
        case .upToDate where userInitiated:
            notice = .message(L10n.t("Ordivo is up to date (\(Self.currentVersion)).", "Ordivo está al día (\(Self.currentVersion))."))
        case .failed where userInitiated:
            notice = .message(L10n.t("Could not check for updates. Try again later.", "No se pudo buscar actualizaciones. Inténtalo más tarde."))
        default:
            break
        }
    }

    private nonisolated static func fetch() async -> Outcome {
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Ordivo", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return .failed }
        return outcome(from: data, current: currentVersion)
    }

    // MARK: Menu

    @objc func checkFromMenu() {
        NotificationCenter.default.post(name: .ordivoOpenMainWindow, object: nil)
        Task { await check(userInitiated: true) }
    }

    @objc func toggleAutomatic() {
        let isOn = UserDefaults.standard.object(forKey: Self.automaticKey) as? Bool ?? true
        UserDefaults.standard.set(!isOn, forKey: Self.automaticKey)
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(toggleAutomatic) {
            item.state = (UserDefaults.standard.object(forKey: Self.automaticKey) as? Bool ?? true) ? .on : .off
        }
        return true
    }
}
