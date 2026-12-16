import Foundation

public enum RepoError: Error, Equatable {
    case volumeAbsent, noVolumeUUID, wrongPassword, notARepository, unsupported
    case unreachable, badCredentials, restic(String)
}

public enum Repository {
    /// Never creates anything: an absent disk must not leave a folder under /Volumes.
    public static func resolve(
        _ destination: Destination, volumes: any VolumeLocating, password: String, s3: S3Keys? = nil
    ) throws -> ResticRepo {
        switch destination {
        case .disk(let d):
            guard let volume = volumes.volume(uuid: d.volumeUUID) else { throw RepoError.volumeAbsent }
            return ResticRepo(path: volume.url.appending(path: d.folder).path, password: password)
        case .s3(let d):
            guard let s3 else { throw RepoError.badCredentials }
            return ResticRepo(path: d.repositoryPath, password: password, environment: d.environment(s3))
        case .smb:
            throw RepoError.unsupported
        }
    }

    public static func create(
        _ repo: ResticRepo, client: ResticClient, timeout: Duration = .seconds(60)
    ) async throws {
        try await perform(["init"], repo, client, timeout)
    }

    public static func attach(
        _ repo: ResticRepo, client: ResticClient, timeout: Duration = .seconds(60)
    ) async throws {
        try await perform(["cat", "config"], repo, client, timeout)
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
        if work.isCancelled { throw RepoError.unreachable }
        switch result.exitCode {
        case 0: return
        case 10: throw RepoError.notARepository
        case 12: throw RepoError.wrongPassword
        default:
            let text = result.stderr.lowercased()
            if ["access denied", "invalidaccesskeyid", "signaturedoesnotmatch",
                "access key id you provided", "signature we calculated"].contains(where: text.contains) {
                throw RepoError.badCredentials
            }
            throw RepoError.restic(result.stderr)
        }
    }
}
