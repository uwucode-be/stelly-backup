import Foundation
import Testing
@testable import StellyCore

@Test func capturesBothStreamsAndExitCode() async throws {
    let r = try await runProcess("/bin/sh", ["-c", "echo a; echo b >&2; exit 3"], environment: [])
    #expect(r.exitCode == 3)
    #expect(String(decoding: r.stdout, as: UTF8.self) == "a\n")
    #expect(String(decoding: r.stderr, as: UTF8.self) == "b\n")
}
