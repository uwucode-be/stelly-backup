import Foundation

public enum RepoError: Error, Equatable {
    case volumeAbsent, noVolumeUUID, wrongPassword, notARepository, unsupported, restic(String)
}

public enum Repository {
    /// Never creates anything: an absent disk must not leave a folder under /Volumes.
    public static func resolve(
        _ destination: Destination, volumes: any VolumeLocating, password: String
    ) throws -> ResticRepo {
        guard case .disk(let d) = destination else { throw RepoError.unsupported }
        guard let volume = volumes.volume(uuid: d.volumeUUID) else { throw RepoError.volumeAbsent }
        return ResticRepo(path: volume.url.appending(path: d.folder).path, password: password)
    }

    public static func create(_ repo: ResticRepo, client: ResticClient) async throws {
        try check(await client.run(["init"], repo: repo))
    }

    public static func attach(_ repo: ResticRepo, client: ResticClient) async throws {
        try check(await client.run(["cat", "config"], repo: repo))
    }

    private static func check(_ result: ResticResult) throws {
        switch result.exitCode {
        case 0: return
        case 10: throw RepoError.notARepository
        case 12: throw RepoError.wrongPassword
        default: throw RepoError.restic(result.stderr)
        }
    }
}
