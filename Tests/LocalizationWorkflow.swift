import Foundation
@testable import OrdivoCore

@main
enum LocalizationWorkflow {
    @MainActor
    static func main() throws {
        defer { L10n.setLanguage(.system) }

        // 1. Explicit English mode
        L10n.setLanguage(.en)
        precondition(!L10n.isSpanish)
        precondition(L10n.t("Organize", "Organizar") == "Organize")
        precondition(DashboardTab.home.localizedTitle == "Home")
        precondition(DashboardTab.settings.localizedTitle == "Settings")
        precondition(SettingsPage.storage.localizedTitle == "Disk & Cloud")
        precondition(SearchKind.project.localizedName == "Code Projects")
        precondition(SearchDate(year: 2026, month: 5, day: 2).display == "May 2, 2026")
        precondition(TemporaryMark.label(1) == "1 day" && TemporaryMark.label(7) == "7 days")
        precondition(AIProvider.none.localizedName == "Off (Local ML Only)")

        // 2. Explicit Spanish mode
        L10n.setLanguage(.es)
        precondition(L10n.isSpanish)
        precondition(L10n.t("Organize", "Organizar") == "Organizar")
        precondition(DashboardTab.home.localizedTitle == "Inicio")
        precondition(SettingsPage.storage.localizedTitle == "Disco y nube")
        precondition(SearchDate(year: 2026, month: 5, day: 2).display == "2 may 2026")
        precondition(TemporaryMark.label(1) == "1 día" && TemporaryMark.label(7) == "7 días")

        // 3. AppSettings round-trip persistence + live switching in AppState
        let app = AppState()
        app.setLanguage(.en)
        precondition(app.settings.appLanguage == .en && !L10n.isSpanish)
        let encoded = try JSONEncoder().encode(app.settings)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: encoded)
        precondition(decoded.appLanguage == .en)

        // 4. Backward compatibility when appLanguage is absent in older brain.json
        var dict = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
        dict.removeValue(forKey: "appLanguage")
        let legacyData = try JSONSerialization.data(withJSONObject: dict)
        let legacyDecoded = try JSONDecoder().decode(AppSettings.self, from: legacyData)
        precondition(legacyDecoded.appLanguage == .system)
    }
}
