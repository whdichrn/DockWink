import XCTest
import AppKit
@testable import DockCounts

final class PreferencesTests: XCTestCase {
    private func withStore(_ test: (PreferencesStore, UserDefaults) throws -> Void) rethrows {
        let name = "DockCountsTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        try test(PreferencesStore(defaults: defaults), defaults)
    }

    func testDefaultsPrioritizeSmartNoiseReductionAndMultiWindowTrigger() {
        let preferences = AppPreferences()
        XCTAssertTrue(preferences.enabled)
        XCTAssertTrue(preferences.badgesEnabled)
        XCTAssertEqual(preferences.badgeVisibility, .auto)
        XCTAssertEqual(preferences.badgeWindowScope, .allWindows)
        XCTAssertTrue(preferences.dockClickEnabled)
        XCTAssertEqual(preferences.triggerMode, .multipleWindows)
        XCTAssertTrue(preferences.minimizeActiveSingleWindow)
        XCTAssertTrue(preferences.secondClickRunsNativeAction)
        XCTAssertTrue(preferences.cmdTabRestoreMinimized)
        XCTAssertEqual(preferences.cmdTabMultiMinimizedBehavior, .showWindowMenu)
        XCTAssertTrue(preferences.cmdTabReopenEmptyApp)
        XCTAssertEqual(preferences.appAppearanceMode, .system)
        XCTAssertEqual(preferences.language, .system)
        XCTAssertEqual(preferences.appearance.preset, .glass)
        XCTAssertEqual(preferences.appearance.size, .compact)
        XCTAssertEqual(preferences.appearance.opacity, 1.0)
        XCTAssertEqual(SettingsTab.allCases, [.general, .dock, .cmdTab, .appearance, .about])
    }

    func testClickActionHandlesActiveSingleWindowAndEdgeGuards() {
        let el = AXUIElementCreateApplication(1)
        let normal = WindowRecord(element: el, title: "Doc", minimized: false, isMain: true)
        let minimized = WindowRecord(element: el, title: "Doc", minimized: true, isMain: false)
        let fullScreen = WindowRecord(element: el, title: "Doc", minimized: false, isMain: true, isFullScreen: true)
        let fixedDialog = WindowRecord(element: el, title: "Alert", minimized: false, isMain: true, canMinimize: false)
        let second = WindowRecord(element: el, title: "Doc 2", minimized: false, isMain: false)

        var prefs = AppPreferences()
        XCTAssertEqual(prefs.clickAction(windows: [normal], isAppActive: true), .minimizeSingleWindow)
        XCTAssertEqual(prefs.clickAction(windows: [normal], isAppActive: false), .passThrough)
        XCTAssertEqual(prefs.clickAction(windows: [minimized], isAppActive: true), .passThrough)
        XCTAssertEqual(prefs.clickAction(windows: [fullScreen], isAppActive: true), .passThrough)
        XCTAssertEqual(prefs.clickAction(windows: [fixedDialog], isAppActive: true), .passThrough)
        XCTAssertEqual(prefs.clickAction(windows: [normal, second], isAppActive: true), .showWindowMenu)

        prefs.triggerMode = .anyWindow
        XCTAssertEqual(prefs.clickAction(windows: [normal], isAppActive: true), .minimizeSingleWindow)
        XCTAssertEqual(prefs.clickAction(windows: [minimized], isAppActive: true), .showWindowMenu)
        XCTAssertEqual(prefs.clickAction(windows: [normal], isAppActive: false), .showWindowMenu)

        prefs.minimizeActiveSingleWindow = false
        XCTAssertEqual(prefs.clickAction(windows: [normal], isAppActive: true), .showWindowMenu)
        prefs.triggerMode = .multipleWindows
        XCTAssertEqual(prefs.clickAction(windows: [normal], isAppActive: true), .passThrough)

        prefs.dockClickEnabled = false
        XCTAssertEqual(prefs.clickAction(windows: [normal, second], isAppActive: true), .passThrough)
    }

    func testIndependentFeatureCombinationsAndTriggerModes() {
        for master in [false, true] {
            for badges in [false, true] {
                for selection in [false, true] {
                    var preferences = AppPreferences()
                    preferences.enabled = master
                    preferences.badgesEnabled = badges
                    preferences.dockClickEnabled = selection
                    XCTAssertEqual(preferences.needsDock, master && (badges || selection))
                    XCTAssertEqual(preferences.showsDockWindowMenu(total: 2), master && selection)
                    XCTAssertFalse(preferences.showsDockWindowMenu(total: 0))

                    preferences.triggerMode = .multipleWindows
                    XCTAssertFalse(preferences.showsDockWindowMenu(total: 1))
                    XCTAssertEqual(preferences.showsDockWindowMenu(total: 3), master && selection)

                    preferences.triggerMode = .anyWindow
                    XCTAssertEqual(preferences.showsDockWindowMenu(total: 1), master && selection)
                }
            }
        }
    }

    func testDockClickCanMinimizeWithoutShowingTheWindowMenu() {
        var prefs = AppPreferences()
        prefs.badgesEnabled = false
        prefs.dockClickShowsWindowMenu = false
        prefs.triggerMode = .anyWindow
        let window = WindowRecord(element: AXUIElementCreateApplication(1), title: "Doc", minimized: false, isMain: true)
        XCTAssertTrue(prefs.needsDock)
        XCTAssertTrue(prefs.needsDockClick)
        XCTAssertEqual(prefs.clickAction(windows: [window], isAppActive: true), .minimizeSingleWindow)
        XCTAssertEqual(prefs.clickAction(windows: [window], isAppActive: false), .passThrough)
        XCTAssertEqual(prefs.clickAction(windows: [window, window], isAppActive: true), .passThrough)
        prefs.dockClickEnabled = false
        XCTAssertFalse(prefs.needsDock)
        XCTAssertEqual(prefs.clickAction(windows: [window], isAppActive: true), .passThrough)
        prefs.dockClickEnabled = true
        prefs.minimizeActiveSingleWindow = false
        XCTAssertFalse(prefs.needsDockClick)
        XCTAssertFalse(prefs.needsDock)
        prefs.badgesEnabled = true
        XCTAssertTrue(prefs.needsDock)
        XCTAssertFalse(prefs.needsDockClick)
    }

    func testCmdTabCanShowWindowMenuWithoutDockServices() {
        let windows = [1, 2].map { WindowRecord(element: AXUIElementCreateApplication(pid_t($0)), title: "Doc", minimized: true) }
        var prefs = AppPreferences()
        prefs.badgesEnabled = false
        prefs.dockClickEnabled = false
        XCTAssertFalse(prefs.needsDock)
        XCTAssertTrue(prefs.needsAnyService)
        XCTAssertEqual(prefs.cmdTabAction(windows: windows, onScreenWindowCount: 0, spaceChangedRecently: false, isRegularApp: true),
                       .showWindowMenu(windows))
        prefs.cmdTabEnabled = false
        XCTAssertFalse(prefs.needsAnyService)
        for targets in [windows, Array(windows.prefix(1)), []] {
            XCTAssertEqual(prefs.cmdTabAction(windows: targets, onScreenWindowCount: 0, spaceChangedRecently: false, isRegularApp: true), .none)
        }
    }

    func testPausingFeaturesPreservesCustomActionsAcrossLaunches() throws {
        for restore in [false, true] {
            var prefs = AppPreferences()
            prefs.cmdTabRestoreMinimized = restore
            prefs.cmdTabReopenEmptyApp = !restore
            prefs.cmdTabMultiMinimizedBehavior = .restoreRecent
            prefs.dockClickShowsWindowMenu = false
            prefs.secondClickRunsNativeAction = false
            let original = prefs
            prefs.cmdTabEnabled = false
            prefs.dockClickEnabled = false
            let data = try JSONEncoder().encode(prefs)
            var loaded = try JSONDecoder().decode(AppPreferences.self, from: data)
            XCTAssertFalse(loaded.needsDockClick)
            XCTAssertFalse(loaded.needsCmdTabEnhancer)
            loaded.cmdTabEnabled = true
            loaded.dockClickEnabled = true
            XCTAssertEqual(loaded, original)
        }
    }

    func testLegacyDisabledFeaturesStayPausedAndOldMenuValueStillWorks() throws {
        let data = Data("""
        {"windowSelectionEnabled":false,"cmdTabRestoreMinimized":false,
         "cmdTabReopenEmptyApp":false,"cmdTabMultiMinimizedBehavior":"showPicker"}
        """.utf8)
        var prefs = try JSONDecoder().decode(AppPreferences.self, from: data)
        XCTAssertFalse(prefs.dockClickEnabled)
        XCTAssertTrue(prefs.dockClickShowsWindowMenu)
        XCTAssertFalse(prefs.cmdTabEnabled)
        XCTAssertFalse(prefs.needsCmdTabEnhancer)
        XCTAssertEqual(prefs.cmdTabMultiMinimizedBehavior, .showWindowMenu)
        prefs.cmdTabEnabled = true
        XCTAssertTrue(prefs.needsCmdTabEnhancer)
        let saved = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(prefs)) as? [String: Any])
        XCTAssertEqual(saved["windowSelectionEnabled"] as? Bool, false)
        XCTAssertEqual(saved["cmdTabMultiMinimizedBehavior"] as? String, "showPicker")
    }

    func testLegacyCustomCmdTabActionsSurviveMigration() throws {
        let data = Data(#"{"cmdTabRestoreMinimized":false,"cmdTabReopenEmptyApp":true}"#.utf8)
        let prefs = try JSONDecoder().decode(AppPreferences.self, from: data)
        XCTAssertTrue(prefs.cmdTabEnabled)
        XCTAssertFalse(prefs.cmdTabRestoreMinimized)
        XCTAssertTrue(prefs.cmdTabReopenEmptyApp)
    }

    func testLegacyPreferencesMigrateSafely() {
        withStore { store, defaults in
            defaults.set(false, forKey: "enabled")
            let legacyOnlyEnabled = store.load()
            XCTAssertFalse(legacyOnlyEnabled.enabled)
            XCTAssertEqual(legacyOnlyEnabled.triggerMode, .multipleWindows)

            let legacyJSON = """
            {
              "enabled": true,
              "badgesEnabled": true,
              "badgeVisibility": "smart",
              "windowSelectionEnabled": true,
              "selectSingleWindow": true,
              "appearance": {
                "surface": "solid",
                "tint": "neutral",
                "backgroundOpacity": 0.2
              }
            }
            """
            defaults.set(Data(legacyJSON.utf8), forKey: PreferencesStore.key)
            let migrated = store.load()
            XCTAssertEqual(migrated.badgeVisibility, .auto)
            XCTAssertEqual(migrated.badgeWindowScope, .allWindows)
            XCTAssertEqual(migrated.triggerMode, .anyWindow)
            XCTAssertTrue(migrated.secondClickRunsNativeAction)
            XCTAssertEqual(migrated.appAppearanceMode, .system)
            XCTAssertEqual(migrated.language, .system)
            XCTAssertEqual(migrated.appearance.preset, .solid)
            XCTAssertEqual(migrated.appearance.opacity, 0.4)

            defaults.set(
                Data("{\"badgeVisibility\":\"minimizedOnly\"}".utf8),
                forKey: PreferencesStore.key
            )
            XCTAssertEqual(store.load().badgeVisibility, .hidden)

            defaults.set(
                Data("{\"badgeVisibility\":\"always\"}".utf8),
                forKey: PreferencesStore.key
            )
            XCTAssertEqual(store.load().badgeVisibility, .always)
        }
    }

    func testAllSettingsPersistAcrossNewStoreInstance() {
        withStore { store, defaults in
            var preferences = AppPreferences()
            preferences.enabled = false
            preferences.badgesEnabled = false
            preferences.badgeVisibility = .hidden
            preferences.badgeWindowScope = .currentDisplay
            preferences.dockClickEnabled = true
            preferences.triggerMode = .anyWindow
            preferences.minimizeActiveSingleWindow = false
            preferences.secondClickRunsNativeAction = false
            preferences.cmdTabRestoreMinimized = false
            preferences.cmdTabMultiMinimizedBehavior = .restoreRecent
            preferences.cmdTabReopenEmptyApp = false
            preferences.appAppearanceMode = .dark
            preferences.windowMenuAppearanceMode = .light
            preferences.badgeAppearanceMode = .system
            preferences.language = .en
            preferences.appearance.preset = .accent
            preferences.appearance.size = .standard
            preferences.appearance.opacity = 0.72
            store.save(preferences)

            XCTAssertEqual(PreferencesStore(defaults: defaults).load(), preferences)
            XCTAssertFalse(defaults.bool(forKey: "enabled"))
        }
    }

    func testLegacyAppearanceMigratesToThreeIndependentModes() throws {
        for mode in AppAppearanceMode.allCases {
            let data = try JSONEncoder().encode(["appearanceMode": mode])
            var prefs = try JSONDecoder().decode(AppPreferences.self, from: data)
            XCTAssertEqual(prefs.appAppearanceMode, mode)
            XCTAssertEqual(prefs.windowMenuAppearanceMode, mode)
            XCTAssertEqual(prefs.badgeAppearanceMode, mode)
            prefs.appAppearanceMode = .dark
            prefs.windowMenuAppearanceMode = .system
            let saved = try JSONEncoder().encode(prefs)
            let reloaded = try JSONDecoder().decode(AppPreferences.self, from: saved)
            XCTAssertEqual(reloaded.windowMenuAppearanceMode, .system)
            XCTAssertEqual(reloaded.badgeAppearanceMode, mode)
            XCTAssertEqual(reloaded.appAppearanceMode, .dark)
        }
    }

    func testAppearanceModeMapsNSAppearanceAndColorScheme() {
        XCTAssertNil(AppAppearanceMode.system.nsAppearance)
        XCTAssertNil(AppAppearanceMode.system.preferredColorScheme)

        XCTAssertEqual(AppAppearanceMode.light.nsAppearance?.name, .aqua)
        XCTAssertEqual(AppAppearanceMode.light.preferredColorScheme, .light)

        XCTAssertEqual(AppAppearanceMode.dark.nsAppearance?.name, .darkAqua)
        XCTAssertEqual(AppAppearanceMode.dark.preferredColorScheme, .dark)
    }

    func testAppLanguageResolution() {
        XCTAssertEqual(AppLanguage.system.resolve(preferredLanguages: ["zh-Hans-CN", "en-US"]), .zhHans)
        XCTAssertEqual(AppLanguage.system.resolve(preferredLanguages: ["zh-Hant-TW"]), .zhHans)
        XCTAssertEqual(AppLanguage.system.resolve(preferredLanguages: ["en-US", "zh-Hans-CN"]), .en)
        XCTAssertEqual(AppLanguage.zhHans.resolve(preferredLanguages: ["en-US"]), .zhHans)
        XCTAssertEqual(AppLanguage.en.resolve(preferredLanguages: ["zh-Hans-CN"]), .en)
        XCTAssertEqual(AppLanguage.system.title(in: .zhHans), "跟随系统")
        XCTAssertEqual(AppLanguage.system.title(in: .en), "System")
    }

    func testIncompleteOrDamagedSettingsHaveSafeDefaultsAndClampValues() {
        withStore { store, defaults in
            defaults.set(
                Data("{\"badgesEnabled\":false,\"appearance\":{\"opacity\":4}}".utf8),
                forKey: PreferencesStore.key
            )
            let loaded = store.load()
            XCTAssertFalse(loaded.badgesEnabled)
            XCTAssertTrue(loaded.dockClickEnabled)
            XCTAssertEqual(loaded.appearance.opacity, 1.0)

            defaults.set(Data("{\"appearance\":{\"opacity\":0.1}}".utf8), forKey: PreferencesStore.key)
            XCTAssertEqual(store.load().appearance.opacity, 0.4)

            defaults.set(Data("broken".utf8), forKey: PreferencesStore.key)
            XCTAssertEqual(store.load(), AppPreferences())
        }
    }

    func testDockPinPreferencesDefaultsPersistenceAndServiceFlag() {
        var prefs = AppPreferences()
        XCTAssertFalse(prefs.dockPinEnabled)
        XCTAssertEqual(prefs.dockPinTarget, .primary)
        XCTAssertTrue(prefs.dockPinMoveWithOption)
        XCTAssertFalse(prefs.needsDockPin)

        // Pin Dock alone keeps needsAnyService active even when Badges, Click and Cmd+Tab are disabled.
        prefs.badgesEnabled = false
        prefs.dockClickEnabled = false
        prefs.cmdTabEnabled = false
        prefs.dockPinEnabled = true
        XCTAssertFalse(prefs.needsDock)
        XCTAssertFalse(prefs.needsCmdTabEnhancer)
        XCTAssertTrue(prefs.needsDockPin)
        XCTAssertTrue(prefs.needsAnyService)

        withStore { store, defaults in
            let fp = DisplayFingerprint(uuid: "UUID-EXT", vendor: 1552, model: 44606, serial: 42, name: "Studio Display")
            var saved = AppPreferences()
            saved.dockPinEnabled = true
            saved.dockPinTarget = .display(fp)
            saved.dockPinMoveWithOption = false
            store.save(saved)

            let reloaded = PreferencesStore(defaults: defaults).load()
            XCTAssertEqual(reloaded, saved)

            // Legacy JSON missing dockPin keys safely defaults dockPin off / primary / option=true.
            defaults.set(Data(#"{"enabled":true,"badgesEnabled":true}"#.utf8), forKey: PreferencesStore.key)
            let legacy = PreferencesStore(defaults: defaults).load()
            XCTAssertFalse(legacy.dockPinEnabled)
            XCTAssertEqual(legacy.dockPinTarget, .primary)
            XCTAssertTrue(legacy.dockPinMoveWithOption)
        }
    }
}
