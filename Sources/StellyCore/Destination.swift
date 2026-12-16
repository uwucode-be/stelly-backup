public struct SMBDestination: Codable, Equatable, Sendable {
    public var host, share, user, folder: String
    public init(host: String, share: String, user: String, folder: String) {
        (self.host, self.share, self.user, self.folder) = (host, share, user, folder)
    }
}

/// `endpoint` is the service address, e.g. https://s3.eu-west-3.amazonaws.com.
public struct S3Destination: Codable, Equatable, Sendable {
    public var endpoint, bucket, prefix: String
    public var region: String?
    /// Also read the data back during the monthly check (downloads are billed).
    public var readData: Bool
    public init(endpoint: String, bucket: String, prefix: String, region: String?, readData: Bool) {
        (self.endpoint, self.bucket, self.prefix) = (endpoint, bucket, prefix)
        (self.region, self.readData) = (region, readData)
    }
}

/// A disk is stored flat, as deliveries 1 and 2 wrote it; the others under their own key.
public enum Destination: Codable, Equatable, Sendable {
    case disk(DiskDestination)
    case smb(SMBDestination)
    case s3(S3Destination)

    /// Only disks have health checks and start backups when plugged in.
    public var diskUUID: String? {
        if case .disk(let disk) = self { disk.volumeUUID } else { nil }
    }

    public var label: String {
        switch self {
        case .disk(let disk): disk.volumeName
        case .smb(let smb): "\(smb.host)/\(smb.share)"
        case .s3(let s3): s3.bucket
        }
    }

    private enum Key: String, CodingKey { case smb, s3 }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        if container.contains(.smb) {
            self = .smb(try container.decode(SMBDestination.self, forKey: .smb))
        } else if container.contains(.s3) {
            self = .s3(try container.decode(S3Destination.self, forKey: .s3))
        } else {
            self = .disk(try DiskDestination(from: decoder))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        if case .disk(let disk) = self { return try disk.encode(to: encoder) }
        var container = encoder.container(keyedBy: Key.self)
        if case .smb(let smb) = self { try container.encode(smb, forKey: .smb) }
        if case .s3(let s3) = self { try container.encode(s3, forKey: .s3) }
    }
}

/// Two tasks on one repository would delete each other's versions: retention does not tell them apart.
public func isUsed(_ destination: Destination, by tasks: [BackupTask]) -> Bool {
    func identity(_ destination: Destination) -> [String] {
        func parts(_ path: String) -> [String] { path.split(separator: "/").map(String.init) }
        return switch destination {
        case .disk(let d): ["disk", d.volumeUUID] + parts(d.folder)
        case .smb(let d): ["smb", normalized(host: d.host), d.share.lowercased()] + parts(d.folder)
        case .s3(let d): ["s3"] + parts(d.endpoint.lowercased()) + [d.bucket] + parts(d.prefix)
        }
    }
    return tasks.contains { identity($0.destination) == identity(destination) }
}

/// What the "test the connection" button says; nil when the error itself is the answer.
public func connectionMessage(for error: RepoError?, existing: Bool, bucket: Bool = true, passwordChecked: Bool = true) -> String? {
    let message: String? = switch error {
    case nil, .wrongPassword: "Sauvegarde trouvée."
    case .notARepository where existing: "Connexion réussie, mais aucune sauvegarde à cet endroit."
    case .notARepository where !existing, .noBucket where !existing:
        bucket ? "Connexion réussie. Le bucket sera créé s'il n'existe pas." : "Connexion réussie."
    default: nil
    }
    return passwordChecked ? message
        : message.map { $0 + " Partage déjà monté : le mot de passe n'a pas été vérifié." }
}
