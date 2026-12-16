import CryptoKit
import Foundation
import os

/// Markdown from the web (GitHub, GitLab, gists, any .md URL) and text shared from other apps.
/// Downloads land in Caches, mirroring the remote paths, so relative links and images keep working:
/// a link to a file that hasn't been fetched yet is fetched when you click it.
///
/// Everything here treats the server as hostile: paths are checked to stay inside the cache, only
/// public https hosts are contacted (also after redirects), sizes are capped while downloading, only
/// images are fetched alongside a document, and every download is quarantined.
nonisolated enum RemoteDocs {
    enum Failure: LocalizedError {
        case notMarkdown(URL), tooLarge, textTooLarge, status(Int), unsupported(URL), privateHost(String), unsafePath, notOpened
        var errorDescription: String? {
            switch self {
            case .notMarkdown(let url): "“\(url.absoluteString)” is a web page, not a Markdown file."
            case .tooLarge: "That file is over 5 MB, too large to read here."
            case .textTooLarge: "That text is over 5 MB, too much to save and show here."
            case .status(404): "Nothing was found at that address. Check the link; private repositories can’t be opened, and a repository link needs a README.md."
            case .status(401), .status(403): "That address needs a sign-in, which Hashtag can’t do. Private repositories can’t be opened."
            case .status(let code): "The server answered \(code) (\(HTTPURLResponse.localizedString(forStatusCode: code)))."
            case .unsupported(let url): "Hashtag can’t open “\(url.absoluteString)”. Links need to start with https://."
            case .privateHost(let host): "“\(host)” is on this computer or your local network. Hashtag only fetches from the public web."
            case .unsafePath: "Hashtag can’t open that address: part of its path (such as “..”, a hidden name or an unusual character) can’t be kept safely as a file."
            case .notOpened: "The document was downloaded, but it wasn’t opened."
            }
        }

        /// The server gave a definite no that asking again soon won't change (as opposed to a
        /// busy server, a time-out or a refusal on our side).
        var isTheServersAnswer: Bool {
            switch self {
            case .status(let code): (400..<500).contains(code) && code != 408 && code != 429
            case .tooLarge, .unsupported, .notMarkdown: true
            case .privateHost, .unsafePath, .notOpened, .textTooLarge: false
            }
        }
    }

    static let documentLimit = 5_000_000
    static let imageLimit = 10_000_000
    /// Roughly how much one document's pictures may add up to.
    static let imageBudget = 30_000_000
    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "svg", "avif", "bmp", "ico", "tif", "tiff", "heic"]

    /// Under the test runner, downloads, their manifest and shared text live in a temporary folder,
    /// so a test can never touch (or be confused by) the real ones.
    static let isTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    private static let testRoot = URL.temporaryDirectory.appending(path: "hashtag-tests", directoryHint: .isDirectory)

    static let cacheRoot: URL = isTesting
        ? testRoot.appending(path: "Remote", directoryHint: .isDirectory)
        : URL.cachesDirectory.appending(path: "com.danleach.hashtag/Remote", directoryHint: .isDirectory)

    static let sharedFolder: URL = isTesting
        ? testRoot.appending(path: "Shared", directoryHint: .isDirectory)
        : URL.applicationSupportDirectory.appending(path: "Hashtag/Shared", directoryHint: .isDirectory)

    // MARK: Addresses

    /// The raw-file URL for a page URL: GitHub blob/repo pages, GitLab blobs, gists. Others pass through.
    static func rawURL(for url: URL) -> URL {
        guard let host = url.host()?.lowercased() else { return url }
        let parts = url.pathComponents.filter { $0 != "/" }
        switch host {
        case "github.com", "www.github.com":
            // /owner/repo/blob/ref/path… → raw; /owner/repo → its README
            if parts.count >= 5, parts[2] == "blob" || parts[2] == "raw" {
                return URL(string: "https://raw.githubusercontent.com/\(parts[0])/\(parts[1])/" + parts[3...].joined(separator: "/")) ?? url
            }
            if parts.count == 2 || (parts.count >= 4 && parts[2] == "tree") {
                let ref = parts.count >= 4 ? parts[3...].joined(separator: "/") : "HEAD"
                return URL(string: "https://raw.githubusercontent.com/\(parts[0])/\(parts[1])/\(ref)/README.md") ?? url
            }
        case "gist.github.com":
            if parts.count >= 2 { return URL(string: "https://gist.githubusercontent.com/\(parts[0])/\(parts[1])/raw") ?? url }
        default:
            // GitLab and friends: /-/blob/ → /-/raw/
            if let range = url.absoluteString.range(of: "/-/blob/") {
                return URL(string: url.absoluteString.replacingCharacters(in: range, with: "/-/raw/")) ?? url
            }
        }
        return url
    }

    /// The page a person would open for a raw-file URL (the reverse of `rawURL`): GitHub's blob page,
    /// GitLab's /-/blob/. Others pass through.
    static func pageURL(for raw: URL) -> URL {
        let parts = raw.pathComponents.filter { $0 != "/" }
        if raw.host()?.lowercased() == "raw.githubusercontent.com", parts.count >= 4 {
            let path = ([parts[0], parts[1], "blob"] + parts[2...]).map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? $0 }
            return URL(string: "https://github.com/" + path.joined(separator: "/")) ?? raw
        }
        if let range = raw.absoluteString.range(of: "/-/raw/") {
            return URL(string: raw.absoluteString.replacingCharacters(in: range, with: "/-/blob/")) ?? raw
        }
        return raw
    }

    /// Only public hosts: no localhost, local names, or private, loopback and link-local addresses,
    /// however the address is spelled (127.1, 0x7f.0.0.1, ::ffff:10.0.0.1, a trailing dot…).
    /// A public name that resolves to a private address is caught by `resolvesPublicly`.
    static func isPublicHost(_ host: String?) -> Bool {
        guard var host = host?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]")) else { return false }
        while host.hasSuffix(".") { host.removeLast() }
        // Still percent-encoded or not ASCII: not a name we can judge.
        guard !host.isEmpty, host.unicodeScalars.allSatisfy({ $0.isASCII }), !host.contains("%") else { return false }
        if host.contains(":") {
            var address = in6_addr()
            guard inet_pton(AF_INET6, host, &address) == 1 else { return false }
            return isPublic(v6: withUnsafeBytes(of: address) { Array($0) })
        }
        // inet_aton reads every spelling a resolver accepts: 127.1, 0177.0.0.1, 0x7f.0.0.1, 2130706433.
        var address = in_addr()
        if inet_aton(host, &address) == 1 { return isPublic(v4: withUnsafeBytes(of: address) { Array($0) }) }
        // No real name ends in a number: whatever this is, it is an address in disguise.
        let last = host.split(separator: ".").last ?? ""
        if last.allSatisfy({ $0.isNumber }) || last.hasPrefix("0x") || !host.contains(".") { return false }
        for suffix in ["localhost", "local", "localdomain", "internal", "lan", "home", "home.arpa"]
        where host == suffix || host.hasSuffix("." + suffix) { return false }
        return true
    }

    /// For an address as the system prints it ("93.184.216.34", "fe80::1%en0"): whether it is
    /// public, or nil if it isn't an address.
    static func isPublicAddress(_ text: String) -> Bool? {
        let plain = String(text.split(separator: "%").first ?? "")
        var v6 = in6_addr()
        if plain.contains(":") {
            return inet_pton(AF_INET6, plain, &v6) == 1 ? isPublic(v6: withUnsafeBytes(of: v6) { Array($0) }) : nil
        }
        var v4 = in_addr()
        return inet_pton(AF_INET, plain, &v4) == 1 ? isPublic(v4: withUnsafeBytes(of: v4) { Array($0) }) : nil
    }

    static func isPublic(v4 b: [UInt8]) -> Bool {
        guard b.count == 4 else { return false }
        if b[0] == 0 || b[0] == 10 || b[0] == 127 || b[0] >= 224 { return false }
        if b[0] == 169 && b[1] == 254 { return false }
        if b[0] == 172 && (16...31).contains(b[1]) { return false }
        if b[0] == 192 && b[1] == 168 { return false }
        if b[0] == 100 && (64...127).contains(b[1]) { return false }  // carrier-grade NAT, Tailscale
        if b[0] == 198 && (18...19).contains(b[1]) { return false }
        return true
    }

    static func isPublic(v6 b: [UInt8]) -> Bool {
        guard b.count == 16 else { return false }
        let embedded = Array(b[12...])
        if b[..<12].allSatisfy({ $0 == 0 }) { return b[12...] != [0, 0, 0, 0] && b[12...] != [0, 0, 0, 1] && isPublic(v4: embedded) }
        if b[0] & 0xfe == 0xfc || b[0] == 0xff { return false }           // unique local, multicast
        if b[0] == 0xfe && b[1] & 0x80 == 0x80 { return false }           // link-local, site-local
        if b[..<10].allSatisfy({ $0 == 0 }) && b[10] == 0xff && b[11] == 0xff { return isPublic(v4: embedded) }  // ::ffff:a.b.c.d
        if b[0] == 0, b[1] == 0x64, b[2] == 0xff, b[3] == 0x9b, b[4..<12].allSatisfy({ $0 == 0 }) { return isPublic(v4: embedded) }  // NAT64 (64:ff9b::/96)
        if b[0] == 0x20, b[1] == 0x02 { return isPublic(v4: Array(b[2..<6])) }                                    // 6to4
        if b[0] == 0, b[1] == 0x64, b[2] == 0xff, b[3] == 0x9b { return false }                                   // 64:ff9b:1::/48, local NAT64 (the public form returned above)
        if b[0] == 0x20, b[1] == 0x01, b[2] == 0, b[3] == 0 { return false }                                      // Teredo: a tunnel to an IPv4 host
        if b[..<8].allSatisfy({ $0 == 0 }) && b[8] == 0xff && b[9] == 0xff && b[10] == 0 && b[11] == 0 { return isPublic(v4: embedded) }  // ::ffff:0:a.b.c.d
        return true
    }

    /// False when the name resolves to any private address (a Tailscale name, a router's DNS entry,
    /// a rebinding trick). A name that doesn't resolve is left for the request to report.
    static func resolvesPublicly(_ host: String) -> Bool {
        var hints = addrinfo()
        hints.ai_socktype = SOCK_STREAM
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &list) == 0, let first = list else { return true }
        defer { freeaddrinfo(first) }
        var next: UnsafeMutablePointer<addrinfo>? = first
        while let info = next {
            if info.pointee.ai_family == AF_INET, let raw = info.pointee.ai_addr {
                let address = raw.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
                if !isPublic(v4: withUnsafeBytes(of: address) { Array($0) }) { return false }
            } else if info.pointee.ai_family == AF_INET6, let raw = info.pointee.ai_addr {
                let address = raw.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee.sin6_addr }
                if !isPublic(v6: withUnsafeBytes(of: address) { Array($0) }) { return false }
            }
            next = info.pointee.ai_next
        }
        return true
    }

    /// https and a public host, or the reason why not.
    static func check(_ url: URL) throws {
        guard url.scheme?.lowercased() == "https" else { throw Failure.unsupported(url) }
        guard isPublicHost(url.host()) else { throw Failure.privateHost(url.host() ?? "") }
    }

    /// `check`, plus a DNS lookup (blocks briefly: call it off the main thread).
    static func checkResolved(_ url: URL) throws {
        try check(url)
        guard let host = url.host(), resolvesPublicly(host) else { throw Failure.privateHost(url.host() ?? "") }
    }

    /// Where a remote file is kept: Caches/…/Remote/<host>/<path>, always with an extension
    /// (<host>_<port> for an unusual port, so two servers on one host don't share files).
    /// nil when any part of the path could step outside the cache (a decoded "/", "..", a leading dot…).
    static func localURL(for remote: URL) -> URL? {
        guard let host = remote.host()?.lowercased(), !host.isEmpty, host.count <= 255,
              host.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }),
              !host.hasPrefix(".") else { return nil }
        var parts = remote.pathComponents.filter { $0 != "/" }
        if parts.isEmpty { parts = ["index"] }
        for part in parts {
            // pathComponents is percent-decoded: "..%2F.." arrives as one part containing slashes.
            // Scalars, not characters: "/" followed by a joiner is one Character that isn't "/".
            let scalars = part.unicodeScalars
            if scalars.isEmpty || scalars.first == "." || part.utf8.count > 200 { return nil }
            if scalars.contains(where: { $0 == "/" || $0 == "\\" || $0 == ":" || $0.value < 0x20 || $0.value == 0x7f
                                         || $0.properties.generalCategory == .format || $0 == "\u{2028}" || $0 == "\u{2029}" }) { return nil }
        }
        // Different ?queries are different documents.
        if let query = remote.query(percentEncoded: true), !query.isEmpty {
            let tag = SHA256.hash(data: Data(query.utf8)).prefix(4).map { String(format: "%02x", $0) }.joined()
            let last = parts.removeLast() as NSString
            let ext = last.pathExtension
            parts.append(last.deletingPathExtension + "-" + tag + (ext.isEmpty ? "" : "." + ext))
        }
        let folder = remote.port.map { $0 == 443 ? host : "\(host)_\($0)" } ?? host
        var url = cacheRoot.appending(path: folder, directoryHint: .isDirectory)
        for part in parts { url.append(component: part) }
        if url.pathExtension.isEmpty { url.appendPathExtension("md") }
        // Belt and braces: the finished path must still be inside the cache.
        let root = cacheRoot.standardizedFileURL.path + "/"
        guard url.standardizedFileURL.path.hasPrefix(root) else { return nil }
        return url
    }

    /// The cache root as `Paths.key` spells it, with a trailing slash. Worked out once (it means
    /// resolving symlinks on disk, and this is asked on the main thread for window titles and
    /// menus); the folder is made first so the answer is the same before and after the first download.
    private static let cacheRootPrefixes: [String] = {
        try? FileManager.default.createDirectory(at: cacheRoot, withIntermediateDirectories: true)
        return rootSpellings(cacheRoot)
    }()

    /// The ways `Paths.key` can spell a path under `root`, each with a trailing slash: with the
    /// symlinks on the way resolved, and as written. A file that doesn't exist yet comes out as
    /// written (resolving stops when the last part is missing), so with the caches folder reached
    /// through a symlink a first download would otherwise not be recognised as inside the cache.
    static func rootSpellings(_ root: URL) -> [String] {
        let resolved = Paths.key(root) + "/"
        let written = Paths.tidy(root.standardizedFileURL.path) + "/"
        return resolved == written ? [resolved] : [resolved, written]
    }

    /// `key` (from `Paths.key`) relative to whichever spelling of the root it begins with.
    static func key(_ key: String, under roots: [String]) -> String? {
        for root in roots where key.hasPrefix(root) { return String(key.dropFirst(root.count)) }
        return nil
    }

    /// A cached path relative to the cache root ("raw.githubusercontent.com/owner/repo/…"), or nil
    /// if `local` isn't in the cache.
    static func cacheKey(_ local: URL) -> String? {
        key(Paths.key(local), under: cacheRootPrefixes)
    }

    /// The remote address a cached path stands for, or nil if `local` isn't in the cache. A file that
    /// was downloaded knows where it came from; one that hasn't been yet (a link in a cached document)
    /// is worked out from its path.
    static func remoteURL(forLocal local: URL) -> URL? {
        guard let key = cacheKey(local) else { return nil }
        if let source = RemoteManifest.shared.record(key)?.source, let url = URL(string: source) { return url }
        var parts = key.split(separator: "/").map(String.init)
        guard !parts.isEmpty else { return nil }
        // "<host>_<port>" back to "<host>:<port>".
        if let mark = parts[0].lastIndex(of: "_"), Int(parts[0][parts[0].index(after: mark)...]) != nil {
            parts[0].replaceSubrange(mark...mark, with: ":")
        }
        let host = parts.removeFirst()
        let path = parts.map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? $0 }.joined(separator: "/")
        return URL(string: "https://" + host + (path.isEmpty ? "" : "/" + path))
    }

    /// Where a cached document came from, for people: "github.com/owner/repo/docs".
    static func place(ofLocal local: URL) -> String? {
        guard let remote = remoteURL(forLocal: local) else { return nil }
        let page = pageURL(for: remote)
        var parts = page.pathComponents.filter { $0 != "/" }
        if !parts.isEmpty { parts.removeLast() }
        // github.com/owner/repo/blob/<ref>/docs reads better without the middle two.
        if page.host() == "github.com", parts.count >= 4, parts[2] == "blob" { parts.removeSubrange(2...3) }
        return ([page.host() ?? ""] + parts).joined(separator: "/")
    }

    static func isRemoteCopy(_ url: URL) -> Bool { remoteURL(forLocal: url) != nil }

    /// The host folder a cached file sits under ("raw.githubusercontent.com"), for same-host checks.
    static func host(ofLocal local: URL) -> String? { remoteURL(forLocal: local)?.host() }

    // MARK: Downloading

    /// Follows redirects only to other public https addresses, and notes the address each
    /// connection really went to: the name was looked up before the request, but the request does
    /// its own lookup, and the two answers can differ.
    private final class RedirectGuard: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let lock = NSLock()
        private var privateAddress: String?

        /// A private address this request connected to, if any is known. (For a reused connection
        /// the system may not report one; it was reported, and checked, when the connection was made.)
        var connectedPrivately: String? {
            lock.lock()
            defer { lock.unlock() }
            return privateAddress
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
            // Through a proxy the address is the proxy's, which says nothing about the server.
            for step in metrics.transactionMetrics where !step.isProxyConnection {
                guard let address = step.remoteAddress, RemoteDocs.isPublicAddress(address) == false else { continue }
                lock.lock()
                privateAddress = address
                lock.unlock()
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            let allowed = request.url.map { (try? RemoteDocs.checkResolved($0)) != nil } ?? false
            completionHandler(allowed ? request : nil)
        }
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 60
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        return URLSession(configuration: config)
    }()

    /// GET with the size capped while it downloads, not after. `accepts` sees the response headers
    /// before any of the body is read.
    @concurrent private static func download(_ url: URL, limit: Int, accept: String,
                                             accepts: @Sendable (HTTPURLResponse) -> Bool = { _ in true }) async throws -> (Data, HTTPURLResponse) {
        try checkResolved(url)
        var request = URLRequest(url: url)
        request.setValue(accept, forHTTPHeaderField: "Accept")
        let watcher = RedirectGuard()
        let (bytes, response) = try await session.bytes(for: request, delegate: watcher)
        guard let http = response as? HTTPURLResponse else { throw Failure.unsupported(url) }
        // A refused redirect arrives here as the 3xx itself.
        guard (200..<300).contains(http.statusCode) else { throw Failure.status(http.statusCode) }
        if let final = http.url { try check(final) }
        guard accepts(http) else { throw Failure.unsupported(url) }
        if http.expectedContentLength > Int64(limit) { throw Failure.tooLarge }
        var data = Data()
        data.reserveCapacity(max(0, min(Int(http.expectedContentLength), limit)))
        for try await byte in bytes {
            data.append(byte)
            if data.count > limit { throw Failure.tooLarge }
        }
        // What came from a private address is thrown away, whatever name it was asked for by.
        // (This is after the fact: the request has reached that address. It keeps the answer
        // out of the app; it does not stop the connection being made.)
        if let address = watcher.connectedPrivately { throw Failure.privateHost(address) }
        return (data, http)
    }

    /// What `fetch` did: the local copy, and whether it kept edits you'd made instead of overwriting them.
    struct Fetched: Sendable {
        let local: URL
        let keptEdits: Bool
    }

    /// Download `url` (a page or raw URL) into the cache. Images are fetched separately (`fetchImages`),
    /// so the document can open first.
    @concurrent static func fetch(_ url: URL) async throws -> Fetched {
        var url = url
        // Typed without a scheme, or http: always go over https.
        if url.scheme?.lowercased() == "http", var c = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            c.scheme = "https"
            url = c.url ?? url
        }
        let raw = rawURL(for: url)
        let (data, response) = try await download(raw, limit: documentLimit, accept: "text/markdown, text/plain;q=0.9, */*;q=0.1")
        let type = response.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
        let head = String(decoding: data.prefix(512), as: UTF8.self).lowercased()
        if type.contains("text/html") || head.contains("<!doctype html") || head.contains("<html") {
            throw Failure.notMarkdown(url)
        }
        guard var local = localURL(for: response.url ?? raw) else { throw Failure.unsafePath }
        // Whatever the address ends in, what is stored is a document: never "x.command" or "x.html".
        if !isDocument(local) {
            local.appendPathExtension("md")
        }
        return try store(data, at: local, source: response.url ?? raw)
    }

    /// Put downloaded `data` in the cache, unless the copy there has been edited since it was
    /// downloaded: that copy is yours and is never written over.
    static func store(_ data: Data, at local: URL, source: URL) throws -> Fetched {
        guard let key = cacheKey(local) else { throw Failure.unsafePath }
        let manifest = RemoteManifest.shared
        let old = manifest.record(key)
        if isEdited(local) {
            if old?.digest == nil {
                // Nothing says what was downloaded. If the copy is what the server has now, it is
                // unchanged and can be recorded as such; if not, it may be yours, so it stays.
                if (try? Data(contentsOf: local)) == data {
                    let now = fileState(local)
                    manifest.set(key, .init(source: source.absoluteString, digest: digest(data), checked: Date(), opened: old?.opened,
                                            size: now?.size, modified: now?.modified))
                    return Fetched(local: local, keptEdits: false)
                }
                manifest.set(key, .init(source: source.absoluteString, digest: nil, checked: Date(), opened: old?.opened))
            } else {
                manifest.update(key) { $0.checked = Date() }
            }
            return Fetched(local: local, keptEdits: true)
        }
        try FileManager.default.createDirectory(at: local.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: local, options: .atomic)
        quarantine(local, from: source)
        let now = fileState(local)
        manifest.set(key, .init(source: source.absoluteString, digest: digest(data), checked: Date(), opened: old?.opened,
                                size: now?.size, modified: now?.modified))
        return Fetched(local: local, keptEdits: false)
    }

    private static func fileState(_ file: URL) -> (size: Int, modified: Date)? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
              let size = (attributes[.size] as? NSNumber)?.intValue, let modified = attributes[.modificationDate] as? Date else { return nil }
        return (size, modified)
    }

    /// What `fetch` stores: Markdown and plain text. Pictures beside them aren't edited here.
    static func isDocument(_ local: URL) -> Bool {
        Markdown.isMarkdown(local) || ["txt", "text"].contains(local.pathExtension.lowercased())
    }

    /// True when a cached document may hold your changes: it no longer matches what was
    /// downloaded, or nothing records what was downloaded (a copy cached by an earlier build, or
    /// the manifest was lost), so it can't be told apart from an edited one and is treated as one.
    static func isEdited(_ local: URL) -> Bool {
        guard let key = cacheKey(local) else { return false }
        let record = RemoteManifest.shared.record(key)
        guard let known = record?.digest else {
            return isDocument(local) && FileManager.default.fileExists(atPath: local.path)
        }
        // Untouched since it was downloaded: no need to read it.
        if let size = record?.size, let modified = record?.modified, let now = fileState(local),
           now.size == size, now.modified == modified { return false }
        guard let current = try? Data(contentsOf: local) else { return false }
        return digest(current) != known
    }

    /// Relative images the cached document uses (up to 40, about 30 MB, images only, same host), so they
    /// show without remote loading. Ones already there are skipped. Returns true if any were added.
    @concurrent static func fetchImages(for local: URL) async -> Bool {
        guard let remote = remoteURL(forLocal: local), let text = try? FolderIndex.readForIndex(local) else { return false }
        var jobs: [(source: URL, target: URL)] = []
        for image in FolderIndex.parse(text, url: local).links where image.isImage && !image.target.contains(":") && !image.target.hasPrefix("/") {
            guard jobs.count < 40, let source = URL(string: image.target, relativeTo: remote)?.absoluteURL,
                  source.host() == remote.host(), source.port == remote.port,
                  imageExtensions.contains(source.pathExtension.lowercased()),
                  let target = localURL(for: source), !jobs.contains(where: { $0.target == target }),
                  !FileManager.default.fileExists(atPath: target.path), !wasRefused(target) else { continue }
            jobs.append((source, target))
        }
        var total = 0
        // Four at a time, stopping once the document's pictures add up to the budget.
        for start in stride(from: 0, to: jobs.count, by: 4) where total < imageBudget {
            let saved = await withTaskGroup(of: Saved?.self) { group in
                for job in jobs[start..<min(start + 4, jobs.count)] {
                    group.addTask { await fetchImage(job.source, to: job.target) }
                }
                return await group.reduce(into: [Saved]()) { if let one = $1 { $0.append(one) } }
            }
            // Noted together: each note rewrites the whole list, under the lock the main thread reads through.
            RemoteManifest.shared.set(saved.map { ($0.key, $0.record) })
            total += saved.reduce(0) { $0 + $1.bytes }
        }
        return total > 0
    }

    private struct Saved: Sendable { let bytes: Int, key: String, record: RemoteManifest.Record }

    /// What was saved (its size, and the note to make of it), or nil. The type and final host
    /// are checked before the body is read.
    @concurrent private static func fetchImage(_ source: URL, to target: URL) async -> Saved? {
        let host = source.host()
        let data: Data, response: HTTPURLResponse
        do {
            (data, response) = try await download(source, limit: imageLimit, accept: "image/*", accepts: {
                $0.value(forHTTPHeaderField: "Content-Type")?.lowercased().hasPrefix("image/") == true && $0.url?.host() == host
            })
        } catch let failure as Failure {
            if failure.isTheServersAnswer { noteRefused(target) }
            return nil
        } catch {
            // Offline, timed out, cancelled: worth trying again next time.
            return nil
        }
        guard let key = cacheKey(target) else { return nil }
        do {
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: target, options: .atomic)
            quarantine(target, from: response.url ?? source)
            return Saved(bytes: max(1, data.count), key: key, record: .init(source: source.absoluteString, digest: nil, checked: Date(), opened: nil))
        } catch { return nil }
    }

    /// Pictures the server has said no to (not there, not a picture, too large) and when, so a
    /// document with dead images doesn't ask for each of them again on every open. Kept in memory:
    /// they are asked for again after a day, or after a restart.
    private static let refused = OSAllocatedUnfairLock(initialState: [String: Date]())

    static func noteRefused(_ target: URL, at date: Date = Date()) {
        refused.withLock { $0[Paths.key(target)] = date }
    }

    static func wasRefused(_ target: URL, now: Date = Date()) -> Bool {
        refused.withLock { $0[Paths.key(target)] }.map { now.timeIntervalSince($0) < 86_400 } ?? false
    }

    // MARK: Marks on downloaded files

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Quarantine the file like a browser download. (iOS has no such mark, and nothing to launch.)
    private static func quarantine(_ file: URL, from source: URL) {
        #if os(macOS)
        var values = URLResourceValues()
        values.quarantineProperties = [
            kLSQuarantineTypeKey as String: kLSQuarantineTypeWebDownload as String,
            kLSQuarantineDataURLKey as String: source.absoluteString,
            kLSQuarantineAgentNameKey as String: "Hashtag",
        ]
        var file = file
        try? file.setResourceValues(values)
        #endif
    }

    /// How long since a cached copy was last fetched or checked against the server.
    static func age(ofLocal local: URL) -> TimeInterval? {
        let checked = cacheKey(local).flatMap { RemoteManifest.shared.record($0)?.checked }
        return (checked ?? LoadedFile.modificationDate(local)).map { Date().timeIntervalSince($0) }
    }

    /// A cached document was opened: it stays for another 30 days. Called on the main thread, so
    /// it only writes when the note is over an hour old.
    static func noteOpened(_ local: URL, now: Date = Date()) {
        guard let key = cacheKey(local), let record = RemoteManifest.shared.record(key),
              now.timeIntervalSince(record.opened ?? .distantPast) > 3600 else { return }
        RemoteManifest.shared.update(key) { $0.opened = now }
    }

    // MARK: Housekeeping

    /// Run at launch: drop downloads not opened for 30 days, then trim the cache to 200 MB (oldest
    /// first). Documents you've edited and anything in `keeping` (the windows about to be restored)
    /// stay. Returns bytes freed.
    @concurrent @discardableResult static func prune(now: Date = Date(), keeping: Set<String> = []) async -> Int {
        var freed = 0
        let fm = FileManager.default
        let manifest = RemoteManifest.shared
        var files: [(url: URL, key: String, date: Date, size: Int)] = []
        if let walk = fm.enumerator(at: cacheRoot, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]) {
            for case let url as URL in walk.allObjects {
                guard let v = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]),
                      v.isRegularFile == true, let key = cacheKey(url) else { continue }
                if keeping.contains(Paths.key(url)) || isEdited(url) { continue }
                let used = max(v.contentModificationDate ?? .distantPast, manifest.record(key)?.opened ?? .distantPast)
                files.append((url, key, used, v.fileSize ?? 0))
            }
        }
        files.sort { $0.date < $1.date }
        var total = files.reduce(0) { $0 + $1.size }
        var removed: [String] = []
        for f in files where now.timeIntervalSince(f.date) > 30 * 86_400 || total > 200_000_000 {
            guard (try? fm.removeItem(at: f.url)) != nil else { continue }
            removed.append(f.key)
            freed += f.size
            total -= f.size
        }
        manifest.remove(removed)
        removeEmptyFolders()
        manifest.dropMissing()
        return freed
    }

    private static func removeEmptyFolders() {
        let fm = FileManager.default
        guard let walk = fm.enumerator(at: cacheRoot, includingPropertiesForKeys: [.isDirectoryKey], options: []) else { return }
        let dirs = walk.compactMap { $0 as? URL }.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
        for dir in dirs.sorted(by: { $0.path.count > $1.path.count }) {
            if (try? fm.contentsOfDirectory(atPath: dir.path))?.isEmpty == true { try? fm.removeItem(at: dir) }
        }
    }

    /// Cached documents that may hold your changes (see `isEdited`).
    @concurrent static func editedCopies() async -> [URL] {
        guard let walk = FileManager.default.enumerator(at: cacheRoot, includingPropertiesForKeys: [.isRegularFileKey]) else { return [] }
        return walk.allObjects.compactMap { $0 as? URL }.filter {
            isDocument($0) && (try? $0.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true && isEdited($0)
        }.sorted { $0.path < $1.path }
    }

    /// Settings → General → Clear: everything downloaded, or everything but the documents you've edited.
    @concurrent static func clearCache(keepingEdited: Bool) async {
        let fm = FileManager.default
        guard keepingEdited else {
            try? fm.removeItem(at: cacheRoot)
            RemoteManifest.shared.removeAll()
            return
        }
        guard let walk = fm.enumerator(at: cacheRoot, includingPropertiesForKeys: [.isRegularFileKey]) else { return }
        for case let url as URL in walk.allObjects {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true, !isEdited(url) else { continue }
            try? fm.removeItem(at: url)
        }
        removeEmptyFolders()
        RemoteManifest.shared.dropMissing()
    }

    @concurrent static func cacheSize() async -> Int {
        guard let walk = FileManager.default.enumerator(at: cacheRoot, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total = 0
        for case let url as URL in walk.allObjects { total += (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0 }
        return total
    }

    // MARK: Shared text

    /// Text shared from another app (Notion, Mail, a selection) saved as a Markdown file to open.
    static func saveShared(_ text: String, title: String?) throws -> URL {
        // The same ceiling as a downloaded document: whatever sent this, it is one document.
        guard text.utf8.count <= documentLimit else { throw Failure.textTooLarge }
        try FileManager.default.createDirectory(at: sharedFolder, withIntermediateDirectories: true)
        let firstLine = text.split(separator: "\n").first.map { String($0) } ?? ""
        let base = (title?.isEmpty == false ? title! : firstLine)
            .replacingOccurrences(of: #"^[#>\-\*\s.]+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"[/:\\?%*|"<>\x00-\x1f]"#, with: "-", options: .regularExpression)
            .prefix(60).trimmingCharacters(in: .whitespaces)
        var url = sharedFolder.appending(path: (base.isEmpty ? "Shared" : base) + ".md")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = sharedFolder.appending(path: "\(base.isEmpty ? "Shared" : base) \(n).md")
            n += 1
        }
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}

/// What Hashtag knows about each download: where it came from, what was downloaded (to tell your
/// edits from the server's), when it was last checked and last opened. Kept in a file beside the
/// cache, because marks on the files themselves don't survive an ordinary save.
nonisolated final class RemoteManifest: @unchecked Sendable {
    struct Record: Codable, Sendable, Equatable {
        var source: String
        var digest: String?
        var checked: Date
        var opened: Date?
        /// The file's size and modification date straight after it was downloaded. While both
        /// still hold, the file hasn't been touched and needn't be read to know it is unedited.
        var size: Int?
        var modified: Date?
    }

    static let shared = RemoteManifest(file: RemoteDocs.cacheRoot.deletingLastPathComponent().appending(path: "Remote.json"))

    private let lock = NSLock()
    private let file: URL
    private var records: [String: Record] = [:]
    private var loaded = false
    /// The file's modification date when `records` last matched it (nil: there was no file).
    /// A different date now means another copy of the app has written it since.
    private var stamp: Date?

    init(file: URL) { self.file = file }

    private func fileStamp() -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
    }

    /// Call with the lock held. Reads the file the first time; with `refresh`, also whenever it
    /// has changed on disk since (one `stat` to find out).
    private func load(refresh: Bool) {
        let now = loaded && !refresh ? stamp : fileStamp()
        if loaded, now == stamp { return }
        var read: [String: Record] = [:]
        if let data = try? Data(contentsOf: file) {
            if let decoded = try? JSONDecoder().decode([String: Record].self, from: data) {
                read = decoded
            } else {
                // Unreadable: set it aside instead of writing over it. Documents with no record
                // count as possibly edited, so starting again loses nothing of yours.
                let aside = file.deletingLastPathComponent().appending(path: "Remote.unreadable.json")
                try? FileManager.default.removeItem(at: aside)
                try? FileManager.default.moveItem(at: file, to: aside)
            }
        }
        records = read
        loaded = true
        stamp = fileStamp()
    }

    /// Every change starts from what is on disk now, so two running copies of the app (a Debug and
    /// a Release build, say) add to each other's records instead of replacing them. The file is
    /// written only when something actually changed.
    private func change(_ body: (inout [String: Record]) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        load(refresh: true)
        var all = records
        body(&all)
        guard all != records else { return }
        records = all
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(all).write(to: file, options: .atomic)
            stamp = fileStamp()
        } catch {
            // Kept in memory; the next change tries the file again.
        }
    }

    func record(_ key: String) -> Record? {
        lock.lock()
        defer { lock.unlock() }
        load(refresh: false)
        return records[key]
    }

    func set(_ key: String, _ record: Record) { change { $0[key] = record } }

    /// Several at once, in one write.
    func set(_ records: [(key: String, record: Record)]) {
        guard !records.isEmpty else { return }
        change { all in for (key, record) in records { all[key] = record } }
    }

    /// Changes a record that exists; a file with no record is left alone.
    func update(_ key: String, _ body: (inout Record) -> Void) {
        change { all in
            guard var record = all[key] else { return }
            body(&record)
            all[key] = record
        }
    }

    func remove(_ keys: [String]) {
        guard !keys.isEmpty else { return }
        change { all in for key in keys { all[key] = nil } }
    }

    func removeAll() { change { $0.removeAll() } }

    /// Forget files that are no longer in the cache. The disk is checked without holding the lock.
    func dropMissing() {
        lock.lock()
        load(refresh: true)
        let keys = Array(records.keys)
        lock.unlock()
        remove(keys.filter { !FileManager.default.fileExists(atPath: RemoteDocs.cacheRoot.appending(path: $0).path) })
    }
}
