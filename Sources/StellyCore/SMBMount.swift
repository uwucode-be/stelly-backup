import Foundation
import NetFS

public protocol ShareMounting: Sendable {
    /// The verified mount point of the share, mounting it if needed.
    func mountPoint(_ destination: SMBDestination, password: String) async throws -> URL
    /// Whether `url` is still that share. Nothing is written elsewhere.
    func holds(_ url: URL, _ destination: SMBDestination) -> Bool
}

/// `mountedFrom` is what statfs reports, e.g. //alexis@nas._smb._tcp.local/My%20Share.
func matches(mountedFrom: String, type: String, destination: SMBDestination) -> Bool {
    guard type == "smbfs", mountedFrom.hasPrefix("//") else { return false }
    let parts = mountedFrom.dropFirst(2).split(separator: "/", maxSplits: 1).map(String.init)
    guard parts.count == 2 else { return false }
    let host = parts[0].split(separator: "@").last.map(String.init) ?? parts[0]
    return normalized(host: host) == normalized(host: destination.host)
        // String equality ignores composed/decomposed accents.
        && (parts[1].removingPercentEncoding ?? parts[1]).lowercased() == destination.share.lowercased()
}

/// The Finder, Bonjour and people write the same server three ways.
func normalized(host: String) -> String {
    var host = (host.removingPercentEncoding ?? host).lowercased()
    for suffix in [".", "._smb._tcp.local", ".local"] where host.hasSuffix(suffix) {
        host.removeLast(suffix.count)
    }
    return host
}

/// A server that answered "no" must be heard about, and not be asked again every minute.
func mountError(_ code: Int32) -> RepoError {
    // NetFS.h: password expired (-5045, -5046), account restricted (-5999), no such share (-5998, -6003).
    [EAUTH, EACCES, EPERM, -5999, -5045, -5046, -5998, -6003].contains(code) ? .badShareCredentials : .unreachable
}

func shareURL(_ destination: SMBDestination) -> URL? {
    var parts = URLComponents()
    (parts.scheme, parts.host, parts.path) = ("smb", destination.host, "/" + destination.share)
    return parts.url
}

public struct SystemShares: ShareMounting {
    private let timeout: TimeInterval
    public init(timeout: TimeInterval = 60) { self.timeout = timeout }

    public func mountPoint(_ destination: SMBDestination, password: String) async throws -> URL {
        if let found = mounted(destination) {
            // The server may be gone while its mount remains: that is "unreachable", not an error.
            guard await answers(within: .seconds(15), {
                (try? FileManager.default.contentsOfDirectory(atPath: found.path)) != nil
            }) else { throw RepoError.unreachable }
            return found
        }
        let code = await mount(destination, password: password)
        if let found = mounted(destination) { return found }
        throw mountError(code)
    }

    public func holds(_ url: URL, _ destination: SMBDestination) -> Bool {
        var info = statfs()
        guard statfs(url.path, &info) == 0, string(info.f_mntonname) == url.path else { return false }
        return matches(mountedFrom: string(info.f_mntfromname), type: string(info.f_fstypename),
                       destination: destination)
    }

    /// A mounted share is reused as it is: the password is then not checked.
    public func mounted(_ destination: SMBDestination) -> URL? {
        var list: UnsafeMutablePointer<statfs>?
        let count = getmntinfo_r_np(&list, MNT_NOWAIT)
        guard count > 0, let list else { return nil }
        defer { free(list) }
        return UnsafeBufferPointer(start: list, count: Int(count)).first {
            matches(mountedFrom: string($0.f_mntfromname), type: string($0.f_fstypename), destination: destination)
        }.map { URL(filePath: string($0.f_mntonname)) }
    }

    /// The password goes to NetFS as a parameter, never in the URL. No window is ever shown.
    private func mount(_ destination: SMBDestination, password: String) async -> Int32 {
        guard let url = shareURL(destination) else { return EINVAL }
        let user = destination.user, timeout = timeout
        return await withCheckedContinuation { continuation in
            let once = Once(continuation)
            // NetFS cannot be interrupted: past the limit, stop waiting for it.
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { once.resume(ETIMEDOUT) }
            DispatchQueue.global().async {
                let open = NSMutableDictionary(dictionary: ["UIOption": "NoUI"])
                // Soft: a server that dies returns errors instead of hanging restic.
                let options = NSMutableDictionary(dictionary: ["SoftMount": true])
                once.resume(NetFSMountURLSync(
                    url as CFURL, nil, user as CFString, password as CFString,
                    open as CFMutableDictionary, options as CFMutableDictionary, nil))
            }
        }
    }
}

private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Int32, Never>?
    init(_ continuation: CheckedContinuation<Int32, Never>) { self.continuation = continuation }
    func resume(_ code: Int32) {
        lock.withLock {
            continuation?.resume(returning: code)
            continuation = nil
        }
    }
}

/// statfs returns fixed-size C character arrays.
private func string<T>(_ tuple: T) -> String {
    withUnsafeBytes(of: tuple) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
}
/// A call on a dead share can block for minutes and cannot be interrupted: stop waiting for it.
func answers(within limit: Duration, _ check: @escaping @Sendable () -> Bool) async -> Bool {
    let (seconds, attoseconds) = limit.components
    return await withCheckedContinuation { continuation in
        let once = Once(continuation)
        DispatchQueue.global().asyncAfter(deadline: .now() + Double(seconds) + Double(attoseconds) / 1e18) {
            once.resume(ETIMEDOUT)
        }
        DispatchQueue.global().async { once.resume(check() ? 0 : EIO) }
    } == 0
}
