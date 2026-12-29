import Foundation
import AppKit

enum ClickActionMode: String, Codable, CaseIterable {
    case appDrawer = "app_drawer"
    case openWindows = "open_windows"

    var displayName: String {
        switch self {
        case .appDrawer: return "Mode 1: App Drawer"
        case .openWindows: return "Mode 2: Open Windows"
        }
    }
}

struct PinnedAppEntry: Codable, Equatable {
    var name: String
    var bundleId: String
    var appPath: String
}

struct VaultAppEntry: Codable, Equatable {
    var name: String
    var bundleId: String
}

struct VaultItem: Codable, Equatable {
    enum Kind: String, Codable {
        case app
        case window
    }

    var id: String
    var kind: Kind
    var bundleId: String
    var appName: String
    var windowTitle: String?

    static func app(name: String, bundleId: String) -> VaultItem {
        VaultItem(id: "app:\(bundleId)", kind: .app, bundleId: bundleId, appName: name, windowTitle: nil)
    }

    static func window(appName: String, bundleId: String, title: String) -> VaultItem {
        let cleanTitle = title.isEmpty ? "Untitled Window" : title
        return VaultItem(id: "win:\(bundleId):\(cleanTitle)", kind: .window, bundleId: bundleId, appName: appName, windowTitle: cleanTitle)
    }
}

struct CharacterEntry: Codable, Equatable {
    var name: String
    var path: String
    var isBundled: Bool
}

struct EasyBotSettings: Codable {
    var clickMode: ClickActionMode = .appDrawer
    var pinnedApps: [PinnedAppEntry] = EasyBotSettings.defaultPinnedApps()
    var patrolEnabled: Bool = true
    var fps: Int = 30
    var scale: Double = 1.0
    var shootBurstsEnabled: Bool = true
    var avoidTypingBar: Bool = true
    var activeCharacterPath: String = ""
    var customCharacters: [CharacterEntry] = []
    var vaultItems: [VaultItem] = []
    var vaultApps: [VaultAppEntry] = [] // legacy migration
    var vaultUnlockSeconds: Int = 20
    var vaultRequireAuth: Bool = true
    var permissionsOnboardingDismissed: Bool = false

    static let defaultsKey = "EasyBotV2Settings"

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        clickMode = try c.decodeIfPresent(ClickActionMode.self, forKey: .clickMode) ?? .appDrawer
        pinnedApps = try c.decodeIfPresent([PinnedAppEntry].self, forKey: .pinnedApps) ?? Self.defaultPinnedApps()
        patrolEnabled = try c.decodeIfPresent(Bool.self, forKey: .patrolEnabled) ?? true
        fps = try c.decodeIfPresent(Int.self, forKey: .fps) ?? 30
        scale = try c.decodeIfPresent(Double.self, forKey: .scale) ?? 1.0
        shootBurstsEnabled = try c.decodeIfPresent(Bool.self, forKey: .shootBurstsEnabled) ?? true
        avoidTypingBar = try c.decodeIfPresent(Bool.self, forKey: .avoidTypingBar) ?? true
        activeCharacterPath = try c.decodeIfPresent(String.self, forKey: .activeCharacterPath) ?? ""
        customCharacters = try c.decodeIfPresent([CharacterEntry].self, forKey: .customCharacters) ?? []
        vaultItems = try c.decodeIfPresent([VaultItem].self, forKey: .vaultItems) ?? []
        vaultApps = try c.decodeIfPresent([VaultAppEntry].self, forKey: .vaultApps) ?? []
        vaultUnlockSeconds = try c.decodeIfPresent(Int.self, forKey: .vaultUnlockSeconds) ?? 20
        vaultRequireAuth = try c.decodeIfPresent(Bool.self, forKey: .vaultRequireAuth) ?? true
        permissionsOnboardingDismissed = try c.decodeIfPresent(Bool.self, forKey: .permissionsOnboardingDismissed) ?? false
    }

    static func defaultPinnedApps() -> [PinnedAppEntry] {
        let candidates: [(String, String, String)] = [
            ("Grok Bot", "com.cursor.grokbot", "/Applications/Grok Bot.app"),
            ("Safari", "com.apple.Safari", "/Applications/Safari.app"),
            ("Google Chrome", "com.google.Chrome", "/Applications/Google Chrome.app"),
            ("Terminal", "com.apple.Terminal", "/System/Applications/Utilities/Terminal.app"),
            ("Finder", "com.apple.finder", "/System/Library/CoreServices/Finder.app"),
            ("Notes", "com.apple.Notes", "/System/Applications/Notes.app"),
        ]
        var list: [PinnedAppEntry] = []
        let fm = FileManager.default
        for (name, bid, path) in candidates {
            if let resolved = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid)?.path {
                list.append(PinnedAppEntry(name: name, bundleId: bid, appPath: resolved))
            } else if fm.fileExists(atPath: path) {
                let b = Bundle(path: path)?.bundleIdentifier ?? bid
                list.append(PinnedAppEntry(name: name, bundleId: b, appPath: path))
            }
        }
        return list
    }

    static func load() -> EasyBotSettings {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              var decoded = try? JSONDecoder().decode(EasyBotSettings.self, from: data) else {
            return EasyBotSettings()
        }
        if decoded.vaultItems.isEmpty && !decoded.vaultApps.isEmpty {
            decoded.vaultItems = decoded.vaultApps.map { VaultItem.app(name: $0.name, bundleId: $0.bundleId) }
        }
        if decoded.pinnedApps.isEmpty {
            decoded.pinnedApps = defaultPinnedApps()
        }
        return decoded
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
    }

    func toCoreConfig() -> EbConfig {
        EbConfig(
            patrol_enabled: patrolEnabled,
            fps: UInt32(fps >= 50 ? 60 : 30),
            scale: Float(scale),
            shoot_bursts_enabled: shootBurstsEnabled,
            avoid_typing_bar: avoidTypingBar
        )
    }
}

final class SettingsStore {
    static let shared = SettingsStore()
    var settings: EasyBotSettings
    var onChange: (() -> Void)?
    var onCharacterChange: (() -> Void)?

    private init() {
        self.settings = EasyBotSettings.load()
    }

    func update(_ block: (inout EasyBotSettings) -> Void, characterChanged: Bool = false) {
        block(&settings)
        settings.save()
        onChange?()
        if characterChanged {
            onCharacterChange?()
        }
    }

    func bundledGhostPath() -> String {
        if let p = Bundle.main.path(forResource: "ghost", ofType: "svg") {
            return p
        }
        return Bundle.main.bundlePath + "/Contents/Resources/ghost.svg"
    }

    func resolvedCharacterPath() -> String {
        let p = settings.activeCharacterPath
        if !p.isEmpty && FileManager.default.fileExists(atPath: p) {
            return p
        }
        return bundledGhostPath()
    }

    func allCharacters() -> [CharacterEntry] {
        var list = [CharacterEntry(name: "Ghost (3/4 Shaded SVG Rig)", path: bundledGhostPath(), isBundled: true)]
        for c in settings.customCharacters where FileManager.default.fileExists(atPath: c.path) {
            list.append(c)
        }
        return list
    }
}
