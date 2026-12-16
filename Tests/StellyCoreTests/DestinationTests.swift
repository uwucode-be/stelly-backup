import Foundation
import Testing
@testable import StellyCore

private func decode(_ json: String) throws -> Destination {
    try JSONDecoder().decode(Destination.self, from: Data(json.utf8))
}

private let s3 = Destination.s3(S3Destination(
    endpoint: "https://s3.example.com", bucket: "sauvegardes", prefix: "mac", region: "eu-west-3", readData: false))
private let smb = Destination.smb(SMBDestination(host: "nas.local", share: "Données", user: "a", folder: "f"))

@Test func oldDiskTaskDecodesAsDisk() throws {
    let destination = try decode(#"{"volumeUUID":"U","volumeName":"uGreen","folder":"StellyBackup/x"}"#)
    #expect(destination == .disk(DiskDestination(volumeUUID: "U", volumeName: "uGreen", folder: "StellyBackup/x")))
    #expect(destination.diskUUID == "U")
    #expect(destination.label == "uGreen")
}

@Test func diskTaskKeepsTheOldShape() throws {
    let data = try JSONEncoder().encode(Destination.disk(DiskDestination(volumeUUID: "U", volumeName: "V", folder: "F")))
    let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
    #expect(object?.keys.sorted() == ["folder", "volumeName", "volumeUUID"])
}

@Test func s3AndSMBRoundTrip() throws {
    for destination in [s3, smb] {
        let data = try JSONEncoder().encode(destination)
        #expect(try JSONDecoder().decode(Destination.self, from: data) == destination)
        #expect(destination.diskUUID == nil)
    }
    #expect(s3.label == "sauvegardes")
    #expect(smb.label == "nas.local/Données")
}

@Test func twoTasksCannotShareARepository() {
    func remote(_ endpoint: String, _ prefix: String) -> Destination {
        .s3(S3Destination(endpoint: endpoint, bucket: "b", prefix: prefix, region: nil, readData: false))
    }
    func disk(_ folder: String) -> Destination {
        .disk(DiskDestination(volumeUUID: "U", volumeName: "V", folder: folder))
    }
    var task = makeTask()
    task.destination = remote("https://S3.example.com/", "mac/docs/")
    #expect(isUsed(remote("https://s3.example.com", "mac//docs"), by: [task]))
    #expect(!isUsed(remote("https://s3.example.com", "mac/autre"), by: [task]))
    #expect(!isUsed(remote("https://s3.example.com", "mac/Docs"), by: [task]))
    task.destination = disk("StellyBackup/x")
    #expect(isUsed(disk("StellyBackup/x/"), by: [task]))
    #expect(!isUsed(disk("StellyBackup/y"), by: [task]))
}
