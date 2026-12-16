import Foundation
import Testing
@testable import StellyCore

@Test func enablingWritesAnAgentThatRestartsOnlyAfterACrash() throws {
    let item = LoginItem(directory: try tempDir().appending(path: "LaunchAgents"))
    #expect(!item.isEnabled)
    try item.enable(executable: "/Applications/Stelly Backup.app/Contents/MacOS/StellyBackup")
    #expect(item.isEnabled)
    let plist = try #require(try PropertyListSerialization.propertyList(
        from: Data(contentsOf: item.file), format: nil) as? [String: Any])
    #expect(plist["Label"] as? String == "local.stelly.backup.login")
    #expect(plist["ProgramArguments"] as? [String]
        == ["/Applications/Stelly Backup.app/Contents/MacOS/StellyBackup"])
    #expect(plist["RunAtLoad"] as? Bool == true)
    #expect((plist["KeepAlive"] as? [String: Bool]) == ["SuccessfulExit": false])
}

@Test func disablingRemovesTheFileAndIsHarmlessTwice() throws {
    let item = LoginItem(directory: try tempDir())
    try item.enable(executable: "/a")
    try item.disable()
    try item.disable()
    #expect(!item.isEnabled)
}
