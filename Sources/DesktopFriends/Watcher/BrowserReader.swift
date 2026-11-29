import AppKit

/// Reads the active tab's URL from the frontmost browser with AppleScript, and can close
/// that tab. This is the only place the app uses the Automation (Apple Events) permission.
/// macOS asks once per browser the first time. Firefox cannot be read, so it is matched as
/// an app only.
@MainActor
final class BrowserReader {
    enum Family {
        case chromium, safari, arc
    }

    static let browsers: [String: Family] = [
        "com.google.Chrome": .chromium,
        "com.brave.Browser": .chromium,
        "com.microsoft.edgemac": .chromium,
        "company.thebrowser.Browser": .arc,
        "com.apple.Safari": .safari,
    ]

    enum ReadResult: Equatable {
        case url(String)
        /// No window or tab, or a page without a web address.
        case none
        /// The user has not allowed Automation for this browser (yet).
        case notPermitted
    }

    /// Browsers we were refused for, and when we may ask again.
    private var refusedUntil: [String: Date] = [:]
    private var scripts: [String: NSAppleScript] = [:]

    static func isBrowser(_ bundleID: String) -> Bool { browsers[bundleID] != nil }

    /// The active tab's URL of a supported browser. Call only while it is frontmost.
    func activeTabURL(bundleID: String, now: Date = Date()) -> ReadResult {
        guard let family = Self.browsers[bundleID] else { return .none }
        if let until = refusedUntil[bundleID], now < until { return .notPermitted }
        let command: String
        switch family {
        case .chromium, .arc: command = "URL of active tab of front window"
        case .safari: command = "URL of front document"
        }
        let source = """
        with timeout of 1 second
            tell application id "\(bundleID)"
                if (count of windows) is 0 then return ""
                return \(command)
            end tell
        end timeout
        """
        var error: NSDictionary?
        let result = script(for: "read:" + bundleID, source: source).executeAndReturnError(&error)
        if let error {
            let code = error[NSAppleScript.errorNumber] as? Int ?? 0
            if code == -1743 {  // errAEEventNotPermitted
                refusedUntil[bundleID] = now.addingTimeInterval(60)
                return .notPermitted
            }
            return .none
        }
        refusedUntil[bundleID] = nil
        let url = result.stringValue ?? ""
        return url.isEmpty ? .none : .url(url)
    }

    /// Closes the active tab. Returns false if the browser refused or is not supported.
    @discardableResult
    func closeActiveTab(bundleID: String) -> Bool {
        guard let family = Self.browsers[bundleID] else { return false }
        let command: String
        switch family {
        case .chromium: command = "close active tab of front window"
        case .arc: command = "tell front window to tell active tab to close"
        case .safari: command = "close current tab of front window"
        }
        let source = """
        with timeout of 1 second
            tell application id "\(bundleID)" to \(command)
        end timeout
        """
        var error: NSDictionary?
        script(for: "close:" + bundleID, source: source).executeAndReturnError(&error)
        return error == nil
    }

    private func script(for key: String, source: String) -> NSAppleScript {
        if let cached = scripts[key] { return cached }
        let script = NSAppleScript(source: source) ?? NSAppleScript()
        scripts[key] = script
        return script
    }
}
