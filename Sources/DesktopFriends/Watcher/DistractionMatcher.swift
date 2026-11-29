import Foundation

/// Decides if the front app or browser tab is a distraction, and if the dog should stay quiet.
enum DistractionMatcher {
    /// Lowercased host of a URL string, without a leading "www.".
    ///
    /// Accepts strings with no scheme ("reddit.com/r/x"). Returns nil for empty strings
    /// and for URLs that are not web pages (about:blank, chrome://, file://).
    static func host(of urlString: String) -> String? {
        address(of: urlString)?.host
    }

    /// Cleans a user typed entry: trims spaces, lowercases, drops scheme, "www.", "*.", path and port.
    static func normalizedDomain(_ entry: String) -> String {
        var host = Substring(cleanHost(split(entry).authority))
        var changed = true
        while changed {
            changed = false
            for prefix in ["*.", "www.", "."] where host.hasPrefix(prefix) && host.count > prefix.count {
                host = host.dropFirst(prefix.count)
                changed = true
            }
        }
        return String(host)
    }

    /// True when `host` is the domain or a subdomain of it.
    ///
    /// The match stops at a dot, so "notreddit.com" does not match "reddit.com".
    static func matches(host: String, domain: String) -> Bool {
        let host = host.lowercased()
        let domain = domain.lowercased()
        guard !host.isEmpty, !domain.isEmpty else { return false }
        return host == domain || host.hasSuffix("." + domain)
    }

    /// True when the user is on a blocked app or site.
    ///
    /// Blocked when the front app's bundle id is in `blockedApps` (case does not matter),
    /// or the URL's host matches a blocked domain, unless the allowlist covers the URL.
    /// An allowlist entry with a path ("youtube.com/watch?v=abc") allows URLs on that host
    /// whose path and query start with that path. An entry without a path allows the whole
    /// domain and its subdomains. Always false when `config.enabled` is false.
    static func isBlocked(url: String?, bundleID: String?, config: WatcherConfig) -> Bool {
        guard config.enabled else { return false }
        let address = url.flatMap { address(of: $0) }
        if let address, isAllowed(address, allowlist: config.allowlist) {
            return false
        }
        if contains(bundleID, in: config.blockedApps) {
            return true
        }
        guard let address else { return false }
        return config.blockedDomains.contains { matches(host: address.host, domain: normalizedDomain($0)) }
    }

    /// True when the dog should make no sound.
    ///
    /// Quiet when `manualQuiet` is on, or the bundle id is in `quietApps`, or the URL's host
    /// matches a quiet domain.
    static func isQuiet(url: String?, bundleID: String?, config: WatcherConfig) -> Bool {
        if config.manualQuiet { return true }
        if contains(bundleID, in: config.quietApps) { return true }
        guard let url, let host = host(of: url) else { return false }
        return config.quietDomains.contains { matches(host: host, domain: normalizedDomain($0)) }
    }

    // MARK: Parsing

    /// A web address cut into the two parts the matcher needs.
    private struct Address {
        /// Lowercased host without "www.".
        var host: String
        /// Path and query, always starting with "/". The part after "#" is dropped.
        var path: String
    }

    /// Cuts text into scheme, authority (user, host, port) and the rest (path, query, fragment).
    /// The scheme is nil when the text does not start with "something://".
    private static func split(_ text: String) -> (scheme: String?, authority: String, rest: String) {
        var body = Substring(text.trimmingCharacters(in: .whitespacesAndNewlines))
        var scheme: String?
        if let mark = body.range(of: "://") {
            let candidate = body[..<mark.lowerBound]
            let isScheme = !candidate.isEmpty && candidate.allSatisfy {
                $0.isLetter || $0.isNumber || $0 == "+" || $0 == "-" || $0 == "."
            }
            if isScheme {
                scheme = candidate.lowercased()
                body = body[mark.upperBound...]
            }
        }
        let end = body.firstIndex { $0 == "/" || $0 == "?" || $0 == "#" } ?? body.endIndex
        return (scheme, String(body[..<end]), String(body[end...]))
    }

    /// Lowercases an authority and drops the user part, the port and dots at the end.
    private static func cleanHost(_ authority: String) -> String {
        var host = Substring(authority.lowercased())
        if let at = host.lastIndex(of: "@") {
            host = host[host.index(after: at)...]
        }
        if host.hasPrefix("["), let close = host.firstIndex(of: "]") {
            // IPv6 address: keep the brackets, drop a port after them.
            host = host[...close]
        } else if let colon = host.lastIndex(of: ":") {
            host = host[..<colon]
        }
        while host.hasSuffix(".") {
            host = host.dropLast()
        }
        return String(host)
    }

    /// Parses a web URL. Returns nil for empty text and for anything that is not http or https.
    private static func address(of urlString: String) -> Address? {
        let pieces = split(urlString)
        if let scheme = pieces.scheme {
            guard scheme == "http" || scheme == "https" else { return nil }
        } else if let colon = pieces.authority.lastIndex(of: ":") {
            // No scheme: a colon is only fine in front of a port number.
            // This keeps out "about:blank", "mailto:" and friends.
            let port = pieces.authority[pieces.authority.index(after: colon)...]
            guard !port.isEmpty, port.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        }
        var host = cleanHost(pieces.authority)
        if host.hasPrefix("www."), host.count > 4 {
            host.removeFirst(4)
        }
        guard !host.isEmpty, !host.contains(where: { $0.isWhitespace }) else { return nil }
        if pieces.scheme == nil {
            // Without a scheme, only take text that looks like a host.
            guard host.contains(".") || host == "localhost" else { return nil }
        }
        return Address(host: host, path: pathAndQuery(pieces.rest))
    }

    /// Path and query without the fragment, always starting with "/".
    private static func pathAndQuery(_ rest: String) -> String {
        var path = Substring(rest)
        if let hash = path.firstIndex(of: "#") {
            path = path[..<hash]
        }
        return path.hasPrefix("/") ? String(path) : "/" + path
    }

    // MARK: Lists

    /// True when an allowlist entry covers the address.
    private static func isAllowed(_ address: Address, allowlist: [String]) -> Bool {
        allowlist.contains { entry in
            guard matches(host: address.host, domain: normalizedDomain(entry)) else { return false }
            var prefix = Substring(pathAndQuery(split(entry).rest))
            while prefix.count > 1, prefix.hasSuffix("/") {
                prefix = prefix.dropLast()
            }
            // No path: the whole domain is allowed.
            if prefix == "/" { return true }
            return address.path.lowercased().hasPrefix(prefix.lowercased())
        }
    }

    /// True when the bundle id is in the list. Case and spaces around it do not matter.
    private static func contains(_ bundleID: String?, in list: [String]) -> Bool {
        guard let id = bundleID?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !id.isEmpty else {
            return false
        }
        return list.contains { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == id }
    }
}
