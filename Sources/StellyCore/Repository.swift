import Foundation

public enum RepoError: Error, Equatable {
    case volumeAbsent, noVolumeUUID, wrongPassword, notARepository, unsupported
    case unreachable, badCredentials, noBucket, unknownHost, wrongRegion, alreadyUsed, badShareCredentials, badFolder, restic(String)
}

/// restic's English lines, turned into what the person has to fix.
func repoError(forS3 stderr: String) -> RepoError {
    let text = stderr.lowercased()
    func has(_ needles: String...) -> Bool { needles.contains(where: text.contains) }
    if has("specified bucket does not exist") { return .noBucket }
    if has("no such host") { return .unknownHost }
    if has("authorizationheadermalformed", "permanentredirect", "the region") { return .wrongRegion }
    if has("access denied", "403 forbidden", "invalidaccesskeyid", "signaturedoesnotmatch",
           "access key id you provided", "signature we calculated") { return .badCredentials }
    return .restic(stderr)
}

public enum Repository {
    /// Never creates anything: an absent disk must not leave a folder under /Volumes.
    public static func resolve(
        _ destination: Destination, volumes: any VolumeLocating, password: String, s3: S3Keys? = nil,
        share: URL? = nil
    ) throws -> ResticRepo {
        func climbs(_ path: String) -> Bool { path.split(separator: "/").contains("..") }
        switch destination {
        case .disk(let d):
            guard !climbs(d.folder) else { throw RepoError.badFolder }
            guard let volume = volumes.volume(uuid: d.volumeUUID) else { throw RepoError.volumeAbsent }
            return ResticRepo(path: volume.url.appending(path: d.folder).path, password: password)
        case .s3(let d):
            guard !climbs(d.prefix) else { throw RepoError.badFolder }
            guard let s3 else { throw RepoError.badCredentials }
            return ResticRepo(path: d.repositoryPath, password: password, environment: d.environment(s3))
        case .smb(let d):
            guard !climbs(d.folder) else { throw RepoError.badFolder }
            guard let share else { throw RepoError.unreachable }
            return ResticRepo(path: share.appending(path: d.folder).path, password: password)
        }
    }

    /// `resolve`, after mounting the share when the destination is one.
    public static func open(
        _ destination: Destination, volumes: any VolumeLocating, shares: any ShareMounting = SystemShares(),
        password: String, s3: S3Keys? = nil, smbPassword: String? = nil
    ) async throws -> ResticRepo {
        var share: URL?
        if case .smb(let d) = destination {
            guard let smbPassword else { throw RepoError.badShareCredentials }
            share = try await shares.mountPoint(d, password: smbPassword)
        }
        return try resolve(destination, volumes: volumes, password: password, s3: s3, share: share)
    }

    public static func create(
        _ repo: ResticRepo, client: ResticClient, timeout: Duration = .seconds(60)
    ) async throws {
        try await perform(["init"], repo, client, timeout)
    }

    public static func attach(
        _ repo: ResticRepo, client: ResticClient, timeout: Duration = .seconds(60)
    ) async throws {
        try await perform(["cat", "config", "--no-lock"], repo, client, timeout)
    }

    /// restic retries a silent server for many minutes: give up when the person is waiting.
    private static func perform(
        _ args: [String], _ repo: ResticRepo, _ client: ResticClient, _ timeout: Duration
    ) async throws {
        var client = client
        client.killAfter = .seconds(2)
        let work = Task { [client] in try await client.run(args, repo: repo) }
        let timer = Task {
            try await Task.sleep(for: timeout)
            work.cancel()
        }
        defer { timer.cancel() }
        let result = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
        // restic keeps retrying a refused request: the reason is in what it wrote before we stopped it.
        let reason = repoError(forS3: result.stderr)
        if work.isCancelled {
            if case .restic = reason { throw RepoError.unreachable }
            throw reason
        }
        switch result.exitCode {
        case 0: return
        case 10: throw RepoError.notARepository
        case 12: throw RepoError.wrongPassword
        default: throw reason
        }
    }
}
