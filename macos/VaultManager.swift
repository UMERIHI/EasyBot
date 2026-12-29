import AppKit
import ApplicationServices
import LocalAuthentication

struct LiveWindowInfo {
    enum FocusTarget {
        case window(AXUIElement)
        case application(pid_t)
    }

    let windowID: CGWindowID?
    let element: FocusTarget
    var axWindow: AXUIElement? {
        if case .window(let window) = element { return window }
        return nil
    }
    let pid: pid_t
    let bundleId: String
    let appName: String
    let title: String
    /// Minimized or on another Space: drawn dimmed in the wheel.
    var dimmed: Bool = false
    var minimized: Bool = false
}

struct LiveAppGroup {
    let pid: pid_t
    let bundleId: String
    let appName: String
    let icon: NSImage
    let isHidden: Bool
    var windows: [LiveWindowInfo]
}

final class VaultManager {
    static let shared = VaultManager()

    private init() {}

    // MARK: - Accessibility Helper (only needed for single-window hide/raise on macOS)

    func hasAccessibility(prompt: Bool = false) -> Bool {
        if !prompt { return AXIsProcessTrusted() }
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let opts = [key: prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(opts)
    }

    func openAccessibilitySettings() {
        _ = hasAccessibility(prompt: true)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func openRecordingSettings() {
        if !CGPreflightScreenCaptureAccess() { _ = CGRequestScreenCaptureAccess() }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    private func frame(of window: AXUIElement) -> CGRect? {
        var rect = CGRect.zero
        var position: CFTypeRef?, size: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &position) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &size) == .success,
              let position, let size, CFGetTypeID(position) == AXValueGetTypeID(),
              CFGetTypeID(size) == AXValueGetTypeID(),
              AXValueGetValue(position as! AXValue, .cgPoint, &rect.origin),
              AXValueGetValue(size as! AXValue, .cgSize, &rect.size) else { return nil }
        return rect
    }

    // MARK: - Live Open Apps & Individual Windows

    // MARK: - Spaces (SkyLight, resolved at runtime)
    // CGWindowList alone cannot tell a real window on another Space / minimized
    // from the invisible helper windows apps keep around. Real windows belong to
    // at least one managed Space; helper windows belong to none.
    private typealias MainConnFn = @convention(c) () -> Int32
    private typealias CopySpacesFn = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?
    private typealias CopyDisplaySpacesFn = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private static let skyLight: UnsafeMutableRawPointer? = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
    private static let mainConn: MainConnFn? = skyLight.flatMap { dlsym($0, "SLSMainConnectionID") }.map { unsafeBitCast($0, to: MainConnFn.self) }
    private static let copySpaces: CopySpacesFn? = skyLight.flatMap { dlsym($0, "SLSCopySpacesForWindows") }.map { unsafeBitCast($0, to: CopySpacesFn.self) }
    private static let copyDisplaySpaces: CopyDisplaySpacesFn? = skyLight.flatMap { dlsym($0, "SLSCopyManagedDisplaySpaces") }.map { unsafeBitCast($0, to: CopyDisplaySpacesFn.self) }

    /// Space ids of every user/fullscreen Space, and the Space currently shown on each display.
    private func managedSpaces() -> (all: Set<Int>, current: Set<Int>)? {
        guard let mainConn = Self.mainConn, let copyDisplaySpaces = Self.copyDisplaySpaces,
              let displays = copyDisplaySpaces(mainConn())?.takeRetainedValue() as? [[String: Any]] else { return nil }
        var all = Set<Int>(), current = Set<Int>()
        for display in displays {
            if let cur = display["Current Space"] as? [String: Any],
               let id = (cur["id64"] ?? cur["ManagedSpaceID"]) as? Int { current.insert(id) }
            for space in display["Spaces"] as? [[String: Any]] ?? [] {
                if let id = (space["id64"] ?? space["ManagedSpaceID"]) as? Int { all.insert(id) }
            }
        }
        return (all, current)
    }

    private func spaces(of id: CGWindowID) -> [Int]? {
        guard let mainConn = Self.mainConn, let copySpaces = Self.copySpaces else { return nil }
        // 7 = all Spaces (current, other, fullscreen)
        return copySpaces(mainConn(), 7, [Int(id)] as CFArray)?.takeRetainedValue() as? [Int] ?? []
    }

    private func axString(_ window: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    private func axBool(_ window: AXUIElement, _ attribute: String) -> Bool {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, attribute as CFString, &value) == .success else { return false }
        return (value as? Bool) ?? false
    }

    /// Real, user-facing windows of one app according to Accessibility (needs the permission).
    private func axUserWindows(_ pid: pid_t) -> [(element: AXUIElement, title: String, frame: CGRect?, minimized: Bool)] {
        var result: [(AXUIElement, String, CGRect?, Bool)] = []
        for element in windows(pid) {
            let minimized = axBool(element, kAXMinimizedAttribute)
            let subrole = axString(element, kAXSubroleAttribute) ?? ""
            // Minimized windows report AXDialog on some apps, so keep those when minimized.
            guard subrole == kAXStandardWindowSubrole || (minimized && subrole == kAXDialogSubrole) else { continue }
            var name = axString(element, kAXTitleAttribute) ?? ""
            if name.isEmpty { name = axString(element, kAXTitleAttribute) ?? "" }
            result.append((element, name, frame(of: element), minimized))
        }
        return result
    }

    func listOpenAppsAndWindows() -> [LiveAppGroup] {
        let myBid = Bundle.main.bundleIdentifier ?? "com.umerihi.easybot"
        let running = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && ($0.bundleIdentifier ?? "") != myBid
        }

        var byPid: [pid_t: LiveAppGroup] = [:]
        for app in running {
            guard let bid = app.bundleIdentifier else { continue }
            let name = app.localizedName ?? bid
            let icon: NSImage
            if let url = app.bundleURL {
                icon = NSWorkspace.shared.icon(forFile: url.path)
            } else {
                icon = app.icon ?? NSImage(size: NSSize(width: 24, height: 24))
            }
            byPid[app.processIdentifier] = LiveAppGroup(
                pid: app.processIdentifier,
                bundleId: bid,
                appName: name,
                icon: icon,
                isHidden: app.isHidden,
                windows: []
            )
        }

        struct Candidate {
            let id: CGWindowID
            let title: String
            let frame: CGRect
            let onscreen: Bool
            var elsewhere: Bool   // on another Space (or minimized)
        }
        // Always ask for every window; optionOnScreenOnly drops other Spaces and minimized windows.
        // Titles are simply empty when Screen Recording is not granted.
        let rows = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements],
                                              kCGNullWindowID) as? [[String: Any]] ?? []
        let managed = managedSpaces()
        var candidates: [pid_t: [Candidate]] = [:]
        for row in rows {
            guard let pid = row[kCGWindowOwnerPID as String] as? pid_t, byPid[pid] != nil,
                  row[kCGWindowLayer as String] as? Int == 0,
                  let id = row[kCGWindowNumber as String] as? CGWindowID,
                  let bounds = row[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  rect.width >= 120, rect.height >= 80,
                  (row[kCGWindowAlpha as String] as? Double ?? 1) > 0.05 else { continue }
            let onscreen = row[kCGWindowIsOnscreen as String] as? Bool ?? false
            var elsewhere = false
            if !onscreen {
                if let managed, let ids = spaces(of: id) {
                    let real = ids.filter { managed.all.contains($0) }
                    guard !real.isEmpty else { continue }   // helper window, not a user window
                    elsewhere = !real.contains { managed.current.contains($0) }
                    if !elsewhere && !byPid[pid]!.isHidden {
                        // On the current Space but not drawn: minimized.
                        elsewhere = true
                    }
                } else {
                    // No Space information: keep plausible windows only.
                    if rect.width == 500 && rect.height == 500 { continue }
                    elsewhere = true
                }
            }
            let name = (row[kCGWindowName as String] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            candidates[pid, default: []].append(Candidate(id: id, title: name, frame: rect,
                                                          onscreen: onscreen, elsewhere: elsewhere))
        }

        let ax = hasAccessibility()
        for (pid, var group) in byPid {
            var pool = candidates[pid] ?? []
            let axWindows = ax ? axUserWindows(pid) : []
            var usedAX = Set<Int>()
            for index in pool.indices {
                let row = pool[index]
                var element: AXUIElement?
                var minimized = false
                var axTitle = ""
                // Match the CG window to an AX window by title, then by frame.
                let free = axWindows.indices.filter { !usedAX.contains($0) }
                var match = free.first { !row.title.isEmpty && axWindows[$0].title == row.title &&
                    (free.filter { axWindows[$0].title == row.title }.count == 1) }
                if match == nil {
                    match = free.first { i in
                        guard let f = axWindows[i].frame else { return false }
                        return abs(f.minX-row.frame.minX) < 3 && abs(f.width-row.frame.width) < 3 &&
                               abs(f.height-row.frame.height) < 3 &&
                               (axWindows[i].minimized || abs(f.minY-row.frame.minY) < 3)
                    }
                }
                if match == nil && free.count == 1 && pool.count == 1 { match = free.first }
                if let m = match {
                    usedAX.insert(m)
                    element = axWindows[m].element
                    minimized = axWindows[m].minimized
                    axTitle = axWindows[m].title
                }
                pool[index].elsewhere = pool[index].elsewhere || minimized
                let base = !row.title.isEmpty ? row.title : axTitle
                let count = pool.count
                let fallback = count == 1 ? group.appName : "\(group.appName) Window \(index + 1)"
                var title = base.isEmpty ? fallback : base
                if minimized { title += " (minimized)" }
                else if pool[index].elsewhere { title += " (other Space)" }
                group.windows.append(LiveWindowInfo(windowID: row.id,
                    element: element.map { .window($0) } ?? .application(pid),
                    pid: pid, bundleId: group.bundleId, appName: group.appName, title: title,
                    dimmed: pool[index].elsewhere, minimized: minimized))
            }
            // AX windows with no CG counterpart (rare): keep real standard windows.
            for i in axWindows.indices where !usedAX.contains(i) && pool.isEmpty {
                let w = axWindows[i]
                if let f = w.frame, f.width < 120 || f.height < 80 { continue }
                var title = w.title.isEmpty ? group.appName : w.title
                if w.minimized { title += " (minimized)" }
                group.windows.append(LiveWindowInfo(windowID: nil, element: .window(w.element), pid: pid,
                    bundleId: group.bundleId, appName: group.appName, title: title,
                    dimmed: w.minimized, minimized: w.minimized))
            }
            // Front windows first, then windows on other Spaces / minimized.
            group.windows.sort { !$0.dimmed && $1.dimmed }
            byPid[pid] = group
        }

        if FileManager.default.fileExists(atPath: "/Users/umer/.easybot-review/dump-windows") {
            let lines = byPid.values.filter { !$0.windows.isEmpty }.map { g in
                "\(g.appName): " + g.windows.map { "\($0.title) [id \($0.windowID ?? 0)\($0.axWindow != nil ? ", ax" : "")]" }.joined(separator: " | ")
            }
            let total = byPid.values.reduce(0) { $0 + $1.windows.count }
            try? ("total \(total)\n" + lines.sorted().joined(separator: "\n") + "\n")
                .write(toFile: "/Users/umer/.easybot-review/easybot-windows.txt", atomically: true, encoding: .utf8)
        }

        return byPid.values.sorted {
            if $0.windows.count != $1.windows.count {
                return $0.windows.count > $1.windows.count
            }
            return $0.appName.localizedCaseInsensitiveCompare($1.appName) == .orderedAscending
        }
    }

    private var marked: [String: AXUIElement] = [:]
    private(set) var locked = false

    private func windows(_ pid: pid_t) -> [AXUIElement] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.15)
        var value: CFTypeRef?
        AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value)
        return value as? [AXUIElement] ?? []
    }

    private func title(of window: AXUIElement) -> String {
        var value: CFTypeRef?
        AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &value)
        let name = value as? String ?? ""
        return name.isEmpty ? "Untitled Window" : name
    }

    func candidate(_ window: LiveWindowInfo, siblings: [LiveWindowInfo]) -> VaultItem {
        let items = SettingsStore.shared.settings.vaultItems
        if let axWindow = window.axWindow, let existing = items.first(where: { item in
            marked[item.id].map { CFEqual($0, axWindow) } ?? false
        }) { return existing }
        var item = VaultItem.window(appName: window.appName, bundleId: window.bundleId, title: window.title)
        if siblings.filter({ $0.title == window.title }).count > 1 || marked[item.id] != nil {
            item.id += "#live-" + UUID().uuidString
        }
        return item
    }

    func toggle(_ item: VaultItem, window: LiveWindowInfo?) {
        let remove = SettingsStore.shared.settings.vaultItems.contains { $0.id == item.id }
        marked[item.id] = remove ? nil : window?.axWindow
        SettingsStore.shared.update { settings in
            if remove { settings.vaultItems.removeAll { $0.id == item.id } }
            else { settings.vaultItems.append(item) }
        }
    }

    private func resolve(_ item: VaultItem) -> AXUIElement? {
        if let element = marked[item.id] { return element }
        guard !item.id.contains("#live-"), hasAccessibility() else { return nil }
        let matches = NSWorkspace.shared.runningApplications.filter { $0.bundleIdentifier == item.bundleId }
            .flatMap { windows($0.processIdentifier) }.filter { title(of: $0) == item.windowTitle }
        return matches.count == 1 ? matches.first : nil
    }

    // MARK: - Focus / Hide / Restore (Apps & Specific Windows)

    func focusApp(bundleId: String) {
        if let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == bundleId }) {
            app.unhide()
            app.activate(options: [.activateAllWindows])
        } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    private func resolveAXWindow(for window: LiveWindowInfo) -> AXUIElement? {
        if let element = window.axWindow { return element }
        guard hasAccessibility(), let id = window.windowID else { return nil }
        let list = axUserWindows(window.pid)
        let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]] ?? []
        let name = rows.first?[kCGWindowName as String] as? String ?? ""
        var rect: CGRect?
        if let b = rows.first?[kCGWindowBounds as String] as? [String: Any] {
            rect = CGRect(dictionaryRepresentation: b as CFDictionary)
        }
        let named = list.filter { !name.isEmpty && $0.title == name }
        var pick = named.count == 1 ? named.first : nil
        if pick == nil, let rect {
            let same = (named.isEmpty ? list : named).filter {
                guard let f = $0.frame else { return false }
                return abs(f.width-rect.width) < 3 && abs(f.height-rect.height) < 3 &&
                    ($0.minimized || (abs(f.minX-rect.minX) < 3 && abs(f.minY-rect.minY) < 3))
            }
            if same.count == 1 { pick = same.first }
        }
        if pick == nil && list.count == 1 { pick = list.first }
        return pick?.element
    }

    @discardableResult
    func closeWindow(_ window: LiveWindowInfo) -> Bool {
        guard hasAccessibility(), let axWin = resolveAXWindow(for: window) else { return false }
        var closeBtnRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axWin, kAXCloseButtonAttribute as CFString, &closeBtnRef) == .success,
              let closeBtnRef, CFGetTypeID(closeBtnRef) == AXUIElementGetTypeID() else { return false }
        let closeBtn = closeBtnRef as! AXUIElement
        return AXUIElementPerformAction(closeBtn, kAXPressAction as CFString) == .success
    }

    func focus(_ window: LiveWindowInfo) {
        if let element = resolveAXWindow(for: window) { focusWindow(element); return }
        if window.minimized, let id = window.bundleId.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
        focus(.application(window.pid))
    }

    func focus(_ target: LiveWindowInfo.FocusTarget) {
        switch target {
        case .application(let pid):
            guard let app = NSRunningApplication(processIdentifier: pid) else { return }
            app.unhide()
            app.activate(options: [.activateAllWindows])
        case .window(let win):
            focusWindow(win)
        }
    }

    private func focusWindow(_ win: AXUIElement) {
        var pid: pid_t = 0
        guard AXUIElementGetPid(win, &pid) == .success,
              let app = NSRunningApplication(processIdentifier: pid) else { return }
        app.unhide()
        app.activate(options: [])
        AXUIElementSetAttributeValue(win, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        AXUIElementSetAttributeValue(win, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(win, kAXRaiseAction as CFString)
    }

    /// Double-click EasyBot or "Hide Vault" -> hides ALL Vault apps AND ALL Vault specific windows!
    func hideVaultItems() {
        let items = SettingsStore.shared.settings.vaultItems
        guard !items.isEmpty else { return }

        locked = true
        let canAX = hasAccessibility(prompt: false)
        let running = NSWorkspace.shared.runningApplications

        for item in items {
            switch item.kind {
            case .app:
                for app in running where app.bundleIdentifier == item.bundleId {
                    app.hide()
                }
            case .window:
                if canAX, let win = resolve(item) {
                    AXUIElementSetAttributeValue(win, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
                }
            }
        }
    }

    func restoreAllVaultItems() {
        locked = false
        let running = NSWorkspace.shared.runningApplications
        for item in SettingsStore.shared.settings.vaultItems {
            switch item.kind {
            case .app:
                for app in running where app.bundleIdentifier == item.bundleId {
                    app.unhide()
                }
            case .window:
                if let win = resolve(item) {
                    AXUIElementSetAttributeValue(win, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
                }
            }
        }
    }

    func hideVaultItem(_ item: VaultItem) {
        let running = NSWorkspace.shared.runningApplications
        switch item.kind {
        case .app:
            for app in running where app.bundleIdentifier == item.bundleId {
                app.hide()
            }
            locked = true
        case .window:
            if hasAccessibility(prompt: false), let win = resolve(item) {
                AXUIElementSetAttributeValue(win, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
                locked = true
            }
        }
    }

    func restoreVaultItem(_ item: VaultItem) {
        let running = NSWorkspace.shared.runningApplications
        switch item.kind {
        case .app:
            for app in running where app.bundleIdentifier == item.bundleId {
                app.unhide()
                app.activate(options: [.activateAllWindows])
            }
        case .window:
            if let win = resolve(item) {
                focusWindow(win)
            }
        }
        let anyStillHidden = SettingsStore.shared.settings.vaultItems.contains { isItemCurrentlyHidden($0) }
        if !anyStillHidden { locked = false }
    }

    func isItemCurrentlyHidden(_ item: VaultItem) -> Bool {
        let running = NSWorkspace.shared.runningApplications
        switch item.kind {
        case .app:
            return running.contains { $0.bundleIdentifier == item.bundleId && $0.isHidden }
        case .window:
            if hasAccessibility(prompt: false), let win = resolve(item) {
                return axBool(win, kAXMinimizedAttribute)
            }
            return locked
        }
    }

    func authenticateVault(reason: String = "Unlock EasyBot Hidden Vault", completion: @escaping (Bool) -> Void) {
        if !SettingsStore.shared.settings.vaultRequireAuth {
            DispatchQueue.main.async { completion(true) }
            return
        }
        let ctx = LAContext()
        var error: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            DispatchQueue.main.async { completion(true) }
            return
        }
        ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, _ in
            DispatchQueue.main.async {
                completion(success)
            }
        }
    }

    func resetPermission(_ service: String, completion: @escaping (Bool) -> Void) {
        let bid = Bundle.main.bundleIdentifier ?? "com.umerihi.easybot"
        DispatchQueue.global(qos: .userInitiated).async {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            proc.arguments = ["reset", service, bid]
            do {
                try proc.run()
                proc.waitUntilExit()
                let ok = proc.terminationStatus == 0
                DispatchQueue.main.async { completion(ok) }
            } catch {
                DispatchQueue.main.async { completion(false) }
            }
        }
    }

    func relaunchApp() {
        let bundlePath = Bundle.main.bundlePath
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/sh")
        proc.arguments = ["-c", "sleep 0.35 && /usr/bin/open -n \"$1\"", "_", bundlePath]
        try? proc.run()
        NSApp.terminate(nil)
    }
}
