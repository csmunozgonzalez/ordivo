import Foundation

/// Every place where Ordivo keeps the user's data, in one spot.
///
/// The app uses the real folders and the Keychain. Builds made for the tests
/// (compiled with `-D ORDIVO_TESTS`, see Tests/run.sh) use the folder in
/// ORDIVO_TEST_HOME and keep API keys in memory, so a test can never read or
/// change the real brain.json, faces, caches, LaunchAgent or Keychain.
enum AppPaths {
    #if ORDIVO_TESTS
    static let testHome: URL = {
        guard let path = ProcessInfo.processInfo.environment["ORDIVO_TEST_HOME"], path.hasPrefix("/") else {
            fatalError("Compilación de tests: falta ORDIVO_TEST_HOME. Usa Tests/run.sh.")
        }
        return URL(fileURLWithPath: path, isDirectory: true)
    }()

    static var applicationSupport: URL { testHome.appendingPathComponent("Application Support", isDirectory: true) }
    static var caches: URL { testHome.appendingPathComponent("Caches", isDirectory: true) }
    static var launchAgents: URL { testHome.appendingPathComponent("LaunchAgents", isDirectory: true) }
    static var legacyLocalIndexes: URL { testHome.appendingPathComponent(".ordivo-local", isDirectory: true) }
    static let secrets: SecretStoring = MemorySecretStore()
    #else
    static var applicationSupport: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
    }
    static var caches: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Caches", isDirectory: true)
    }
    static var launchAgents: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents", isDirectory: true)
    }
    /// Older builds kept private indexes next to Ordivo.app.
    static var legacyLocalIndexes: URL {
        Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent(".ordivo-local", isDirectory: true)
    }
    static var secrets: SecretStoring { KeychainSecretStore.shared }
    #endif
}
