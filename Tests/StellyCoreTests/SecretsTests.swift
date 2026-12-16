import Foundation
import Testing
@testable import StellyCore

@Test func passwordIs32CharsAndUnique() {
    let a = generatePassword(), b = generatePassword()
    #expect(a.count == 32)
    #expect(a != b)
}

@Test func recoverySheetContainsPasswordVolumeFolderAndCommand() {
    let sheet = recoverySheet(task: makeTask(), password: "s3cret")
    #expect(sheet.contains("s3cret"))
    #expect(sheet.contains("restic -r \"/Volumes/T7/StellyBackup/t\" restore latest --target"))
}

@Test func memoryStoreRoundTrips() throws {
    let store = MemoryStore()
    let id = UUID()
    #expect(try store.get(id) == nil)
    try store.set("a", for: id)
    #expect(try store.get(id) == "a")
    try store.delete(id)
    #expect(try store.get(id) == nil)
}

@Test func oneTimeAuthorizationKeepsTheTaskLocked() {
    let store = MemoryStore()
    let once = UUID(), always = UUID()
    store.set("a", for: once)
    store.set("b", for: always)
    store.lock(once)  // readable when asked, but still asks next time, like "Autoriser"
    #expect(stillLocked([once, always], secrets: store) == [once])
}
