import Foundation

public struct Volume: Equatable, Sendable {
    public let uuid: String
    public let name: String
    public let url: URL
    public init(uuid: String, name: String, url: URL) {
        (self.uuid, self.name, self.url) = (uuid, name, url)
    }
}

public protocol VolumeLocating: Sendable {
    func mounted() -> [Volume]
}

public extension VolumeLocating {
    func volume(uuid: String) -> Volume? { mounted().first { $0.uuid == uuid } }
}

public struct SystemVolumes: VolumeLocating {
    public init() {}

    /// Volumes without a UUID are left out: they cannot be recognised reliably.
    public func mounted() -> [Volume] {
        let keys: [URLResourceKey] = [.volumeUUIDStringKey, .volumeNameKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys) ?? []
        return urls.compactMap { url in
            // A fresh URL each time: resource values are cached on the instance.
            let fresh = URL(filePath: url.path, directoryHint: .isDirectory)
            guard let values = try? fresh.resourceValues(forKeys: Set(keys)),
                  let uuid = values.volumeUUIDString else { return nil }
            return Volume(uuid: uuid, name: values.volumeName ?? url.lastPathComponent, url: fresh)
        }
    }
}
