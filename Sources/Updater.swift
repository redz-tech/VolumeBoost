import AppKit
import Combine
import Security
import os

// Updates the app from its GitHub Releases. The same file is used by every app
// of the family; it needs only `UpdateRepository` ("owner/name") in Info.plist
// and release assets named `<CFBundleExecutable>-<version>.zip`.
//
// Safety: an update is installed only if macOS confirms that it is signed with
// the same Developer ID team as the running app, notarized by Apple, has the
// same bundle identifier and a higher version. Copies built locally (Apple
// Development or ad-hoc signature) are never replaced: for them the updater
// only points to the download page.

/// One release on GitHub.
struct AppRelease {
    let version: String
    let zipURL: URL
    let pageURL: URL
    let notes: String
}

/// The steps of an update, free of any user interface, so they can be tested.
enum UpdateSteps {
    enum Failure: LocalizedError {
        case badAnswer
        case noAsset
        case notAnApp
        case notTrusted
        case wrongVersion

        var errorDescription: String? {
            switch self {
            case .badAnswer:
                return L10n.text("GitHub gave an unexpected answer.", "GitHub ответил что-то непонятное.")
            case .noAsset:
                return L10n.text("The release has no file for this app.", "В выпуске нет файла этой программы.")
            case .notAnApp:
                return L10n.text("The downloaded file has no app inside.", "В скачанном файле нет программы.")
            case .notTrusted:
                return L10n.text("The downloaded app isn't signed by this app's developer or isn't notarized by Apple.",
                                 "Скачанная программа не подписана разработчиком этой программы или не проверена Apple.")
            case .wrongVersion:
                return L10n.text("The downloaded app is not newer than this one.",
                                 "Скачанная программа не новее этой.")
            }
        }
    }

    // MARK: Asking GitHub

    private struct GitHubRelease: Decodable {
        struct Asset: Decodable {
            let name: String
            let browser_download_url: URL
        }
        let tag_name: String
        let html_url: URL
        let body: String?
        let assets: [Asset]
    }

    /// The latest published release (GitHub leaves out drafts and pre-releases).
    static func latestRelease(repository: String, executable: String, userAgent: String) async throws -> AppRelease {
        guard let url = URL(string: "https://api.github.com/repos/\(repository)/releases/latest") else {
            throw Failure.badAnswer
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let release = try? JSONDecoder().decode(GitHubRelease.self, from: data)
        else { throw Failure.badAnswer }

        let version = release.tag_name.hasPrefix("v") ? String(release.tag_name.dropFirst()) : release.tag_name
        guard let asset = release.assets.first(where: { $0.name == "\(executable)-\(version).zip" }) else {
            throw Failure.noAsset
        }
        return AppRelease(version: version, zipURL: asset.browser_download_url, pageURL: release.html_url,
                          notes: release.body ?? "")
    }

    /// "1.10" is newer than "1.9"; missing parts count as zero.
    static func isNewer(_ version: String, than current: String) -> Bool {
        let a = version.split(separator: ".").map { Int($0) ?? 0 }
        let b = current.split(separator: ".").map { Int($0) ?? 0 }
        for index in 0..<max(a.count, b.count) {
            let x = index < a.count ? a[index] : 0
            let y = index < b.count ? b[index] : 0
            if x != y { return x > y }
        }
        return false
    }

    // MARK: Downloading

    /// Downloads and unpacks the release into `folder` (emptied first).
    /// Returns the unpacked app.
    static func download(_ release: AppRelease, into folder: URL) async throws -> URL {
        let files = FileManager.default
        try? files.removeItem(at: folder)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)

        let (temporary, response) = try await URLSession.shared.download(from: release.zipURL)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure.badAnswer }
        let zip = folder.appendingPathComponent("update.zip")
        try files.moveItem(at: temporary, to: zip)

        let unpacked = folder.appendingPathComponent("unpacked")
        try await Task.detached {
            let ditto = Process()
            ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            ditto.arguments = ["-x", "-k", zip.path, unpacked.path]
            try ditto.run()
            ditto.waitUntilExit()
            if ditto.terminationStatus != 0 { throw Failure.notAnApp }
        }.value
        try? files.removeItem(at: zip)

        let items = try files.contentsOfDirectory(at: unpacked, includingPropertiesForKeys: nil)
        guard let app = items.first(where: { $0.pathExtension == "app" }) else { throw Failure.notAnApp }
        return app
    }

    // MARK: Trust

    /// Signed with a Developer ID certificate (not Apple Development, not ad-hoc).
    private static let developerID =
        "anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists "
        + "and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"

    /// The Developer ID team of the running app; nil for a local build.
    static func ownTeamID() -> String? {
        var code: SecCode?
        var staticCode: SecStaticCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
              satisfies(staticCode, developerID)
        else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation),
                                            &info) == errSecSuccess,
              let team = (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
        else { return nil }
        return team
    }

    /// Checks the downloaded app and returns its version.
    static func verify(_ app: URL, bundleID: String, teamID: String, newerThan current: String) throws -> String {
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &staticCode) == errSecSuccess, let staticCode,
              satisfies(staticCode, "\(developerID) and identifier \"\(bundleID)\" "
                        + "and certificate leaf[subject.OU] = \"\(teamID)\" and notarized")
        else { throw Failure.notTrusted }

        guard let info = Bundle(url: app)?.infoDictionary,
              info["CFBundleIdentifier"] as? String == bundleID,
              let version = info["CFBundleShortVersionString"] as? String,
              isNewer(version, than: current)
        else { throw Failure.wrongVersion }
        return version
    }

    private static func satisfies(_ code: SecStaticCode, _ text: String) -> Bool {
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess,
              let requirement
        else { return false }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        return SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
    }

    // MARK: Installing

    /// Puts the new app in place of the old one. A running app keeps working
    /// from the old files until it quits.
    static func install(_ newApp: URL, replacing target: URL) throws {
        _ = try FileManager.default.replaceItemAt(target, withItemAt: newApp)
    }
}

/// Checks for updates, downloads them in the background and installs them on
/// request or when the app quits. Lives on the main thread.
@MainActor
final class Updater: ObservableObject {
    static let shared = Updater()

    enum State: Equatable {
        case idle
        case checking
        /// A newer version exists, but this copy can't update itself.
        case available(version: String)
        /// Downloaded and verified, ready to install.
        case ready(version: String)
    }

    @Published private(set) var state: State = .idle
    @Published var checksAutomatically: Bool {
        didSet { UserDefaults.standard.set(checksAutomatically, forKey: Self.autoKey) }
    }

    private static let autoKey = "updateAutomatically"
    private static let lastCheckKey = "updateLastCheck"
    private static let checkInterval: TimeInterval = 24 * 60 * 60

    private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "app", category: "update")
    private let info = Bundle.main.infoDictionary ?? [:]
    private var release: AppRelease?
    private var downloadedApp: URL?
    private var timer: Timer?

    private var appName: String { info["CFBundleName"] as? String ?? "App" }
    private var currentVersion: String { info["CFBundleShortVersionString"] as? String ?? "0" }
    private var bundleID: String { Bundle.main.bundleIdentifier ?? "" }

    private init() {
        UserDefaults.standard.register(defaults: [Self.autoKey: true])
        checksAutomatically = UserDefaults.standard.bool(forKey: Self.autoKey)
    }

    /// Starts the daily check. Call once at launch.
    func start() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in self?.checkIfDue() }
        timer = Timer.scheduledTimer(withTimeInterval: 60 * 60, repeats: true) { _ in
            MainActor.assumeIsolated { [weak self] in self?.checkIfDue() }
        }
    }

    // MARK: Menu

    /// Title for the menu item: "Check for Updates…" or the update waiting.
    var menuTitle: String {
        switch state {
        case .ready(let version):
            return L10n.text("Install Version \(version) and Relaunch", "Установить версию \(version) и перезапустить")
        case .available(let version):
            return L10n.text("Version \(version) Is Available…", "Доступна версия \(version)…")
        case .checking:
            return L10n.text("Checking for Updates…", "Проверяю обновления…")
        case .idle:
            return L10n.text("Check for Updates…", "Проверить обновления…")
        }
    }

    /// For apps with a window: a note that the update waits for the quit.
    var quitNote: String? {
        guard case .ready(let version) = state else { return nil }
        return L10n.text("Version \(version) will be installed when you quit.",
                         "Версия \(version) установится при выходе из программы.")
    }

    static let automaticTitle = L10n.text("Check for Updates Automatically", "Проверять обновления автоматически")

    var hasUpdate: Bool {
        switch state {
        case .ready, .available: return true
        default: return false
        }
    }

    /// What the menu item does in each state.
    func menuAction() {
        switch state {
        case .ready: installAndRelaunch()
        case .available: openReleasePage()
        case .checking: break
        case .idle: Task { await check(byUser: true) }
        }
    }

    // MARK: Checking

    private func checkIfDue() {
        guard checksAutomatically, state == .idle else { return }
        let last = UserDefaults.standard.object(forKey: Self.lastCheckKey) as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) >= Self.checkInterval else { return }
        Task { await check(byUser: false) }
    }

    private func check(byUser: Bool) async {
        guard state == .idle,
              let repository = info["UpdateRepository"] as? String,
              let executable = info["CFBundleExecutable"] as? String
        else { return }
        state = .checking
        UserDefaults.standard.set(Date(), forKey: Self.lastCheckKey)

        let found: AppRelease
        do {
            found = try await UpdateSteps.latestRelease(
                repository: repository, executable: executable,
                userAgent: "\(executable)/\(currentVersion) (macOS)")
        } catch {
            log.info("check failed: \(error.localizedDescription, privacy: .public)")
            state = .idle
            if byUser { alert(L10n.text("Couldn't check for updates", "Не удалось проверить обновления"),
                              error.localizedDescription) }
            return
        }

        guard UpdateSteps.isNewer(found.version, than: currentVersion) else {
            log.info("up to date: \(self.currentVersion, privacy: .public)")
            state = .idle
            if byUser { alert(L10n.text("You're up to date", "Установлена последняя версия"),
                              L10n.text("\(appName) \(currentVersion) is the latest version.",
                                        "\(appName) \(currentVersion) — последняя версия.")) }
            return
        }
        release = found
        log.info("found \(found.version, privacy: .public)")

        guard let team = UpdateSteps.ownTeamID(), canReplaceItself else {
            state = .available(version: found.version)
            if byUser { offerDownloadPage(found) }
            return
        }

        do {
            let folder = try cacheFolder()
            let app = try await UpdateSteps.download(found, into: folder)
            _ = try UpdateSteps.verify(app, bundleID: bundleID, teamID: team, newerThan: currentVersion)
            downloadedApp = app
            state = .ready(version: found.version)
            log.info("\(found.version, privacy: .public) downloaded and verified")
            if byUser { offerInstall(found) }
        } catch {
            log.error("download failed: \(error.localizedDescription, privacy: .public)")
            state = .available(version: found.version)
            if byUser { alert(L10n.text("Couldn't download the update", "Не удалось скачать обновление"),
                              error.localizedDescription) }
        }
    }

    /// False for a copy that macOS runs from a temporary place or that sits
    /// in a folder the user can't write to.
    private var canReplaceItself: Bool {
        let path = Bundle.main.bundlePath
        guard !path.contains("/AppTranslocation/") else { return false }
        return FileManager.default.isWritableFile(atPath: (path as NSString).deletingLastPathComponent)
    }

    private func cacheFolder() throws -> URL {
        let caches = try FileManager.default.url(for: .cachesDirectory, in: .userDomainMask,
                                                 appropriateFor: nil, create: true)
        return caches.appendingPathComponent(bundleID).appendingPathComponent("Update")
    }

    // MARK: Installing

    func installAndRelaunch() {
        guard installDownloaded() else { return }
        // Wait for this process to end, then open the new version.
        let relaunch = Process()
        relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
        relaunch.arguments = ["-c", "while /bin/kill -0 \"$0\" 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open \"$1\"",
                              String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundlePath]
        try? relaunch.run()
        NSApp.terminate(nil)
    }

    /// Installs a downloaded update without relaunching. Call when quitting.
    func installOnQuit() {
        _ = installDownloaded(quietly: true)
    }

    @discardableResult
    private func installDownloaded(quietly: Bool = false) -> Bool {
        guard case .ready = state, let app = downloadedApp else { return false }
        do {
            try UpdateSteps.install(app, replacing: Bundle.main.bundleURL)
            state = .idle
            downloadedApp = nil
            log.info("installed")
            return true
        } catch {
            log.error("install failed: \(error.localizedDescription, privacy: .public)")
            if !quietly { alert(L10n.text("Couldn't install the update", "Не удалось установить обновление"),
                                error.localizedDescription) }
            return false
        }
    }

    // MARK: Dialogs

    private func offerInstall(_ release: AppRelease) {
        let answer = ask(L10n.text("Version \(release.version) is available", "Доступна версия \(release.version)"),
                         notes(of: release),
                         [L10n.text("Install and Relaunch", "Установить и перезапустить"), L10n.text("Later", "Позже")])
        if answer == .alertFirstButtonReturn { installAndRelaunch() }
    }

    private func offerDownloadPage(_ release: AppRelease) {
        let reason = UpdateSteps.ownTeamID() == nil
            ? L10n.text("This copy was built on this Mac, so it doesn't update itself.",
                        "Эта копия собрана на этом Mac, поэтому сама не обновляется.")
            : L10n.text("\(appName) can't replace itself in its current folder. Move it to Applications.",
                        "\(appName) не может заменить себя в текущей папке. Перенесите программу в «Программы».")
        let answer = ask(L10n.text("Version \(release.version) is available", "Доступна версия \(release.version)"),
                         reason + "\n\n" + notes(of: release),
                         [L10n.text("Open Download Page", "Открыть страницу загрузки"), L10n.text("Later", "Позже")])
        if answer == .alertFirstButtonReturn { openReleasePage() }
    }

    private func openReleasePage() {
        if let url = release?.pageURL { NSWorkspace.shared.open(url) }
    }

    /// The release notes in the interface language. GitHub notes of this
    /// family have an "**English**" and a "**Русский**" part.
    private func notes(of release: AppRelease) -> String {
        let text = release.notes.replacingOccurrences(of: "\r\n", with: "\n")
        let parts = text.components(separatedBy: "**Русский**")
        let chosen = L10n.isRussian && parts.count > 1 ? parts[1] : parts[0]
        return chosen.replacingOccurrences(of: "**English**", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func alert(_ title: String, _ text: String) {
        _ = ask(title, text, [])
    }

    private func ask(_ title: String, _ text: String, _ buttons: [String]) -> NSApplication.ModalResponse {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        for button in buttons { alert.addButton(withTitle: button) }
        return alert.runModal()
    }
}
