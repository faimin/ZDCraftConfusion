import Foundation
import Testing
@testable import ConfutionCore

struct LlamaRuntimeProbeTests {
    @Test func acceptsRequiredFlagsAndRejectsMissingOfflineFlag() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        for offline in [true, false] {
            let help = "--single-turn --no-display-prompt --no-conversation --simple-io --color --model --file --n-predict --ctx-size" + (offline ? " --offline" : "")
            let file = try directory.write("runtime", "#!/bin/sh\n[ \"$1\" = '--help' ] || exit 9\nprintf '%s' '\(help)'\n")
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
            if offline {
                try await LlamaRuntimeProbe.validate(executable: file)
            } else {
                await #expect(throws: LlamaRuntimeError.incompatible) { try await LlamaRuntimeProbe.validate(executable: file) }
            }
        }
    }

    @Test func nonzeroHelpAndSubstringLookalikesAreNotCompatible() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        for body in ["exit 2", "echo '--offline-fake --single-turn-fake'"] {
            let file = try directory.write("runtime", "#!/bin/sh\n\(body)\n")
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
            await #expect(throws: LlamaRuntimeError.incompatible) { try await LlamaRuntimeProbe.validate(executable: file) }
        }
    }
}
