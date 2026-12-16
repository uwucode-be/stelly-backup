import Foundation

public struct S3Keys: Codable, Equatable, Sendable {
    public var accessKey, secretKey: String
    public init(accessKey: String, secretKey: String) {
        (self.accessKey, self.secretKey) = (accessKey, secretKey)
    }
}

extension S3Destination {
    /// restic's repository address: `s3:<endpoint>/<bucket>/<prefix>`.
    public var repositoryPath: String {
        let slash = CharacterSet(charactersIn: "/")
        let parts = [endpoint, bucket, prefix].map { $0.trimmingCharacters(in: slash) }
        return "s3:" + parts.filter { !$0.isEmpty }.joined(separator: "/")
    }

    func environment(_ keys: S3Keys) -> [String: String] {
        var variables = ["AWS_ACCESS_KEY_ID": keys.accessKey, "AWS_SECRET_ACCESS_KEY": keys.secretKey]
        if let region, !region.isEmpty { variables["AWS_DEFAULT_REGION"] = region }
        return variables
    }
}

public extension SecretStore {
    /// S3 keys are kept as one secret per task.
    func s3Keys(for id: UUID) throws -> S3Keys? {
        try get(id).map { try JSONDecoder().decode(S3Keys.self, from: Data($0.utf8)) }
    }

    func setS3Keys(_ keys: S3Keys, for id: UUID) throws {
        try set(String(decoding: JSONEncoder().encode(keys), as: UTF8.self), for: id)
    }
}
