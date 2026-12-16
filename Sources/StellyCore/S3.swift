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
