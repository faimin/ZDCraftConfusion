import Foundation
import Testing
@testable import ConfutionCore

struct GitLFSPointerTests {
    private let hash = String(repeating: "a", count: 64)

    @Test func recognizesCanonicalPointerWithoutReadingPayload() {
        let data = Data("version https://git-lfs.github.com/spec/v1\noid sha256:\(hash)\nsize 12345\n".utf8)
        #expect(GitLFSPointer.inspect(data) == .pointer(sha256: hash, size: 12345))
        #expect(GitLFSPointer.inspect(Data()) == .notPointer)
        #expect(GitLFSPointer.inspect(Data("struct Source {}".utf8)) == .notPointer)
    }

    @Test func refusesMalformedFutureAndExtendedPointersRatherThanTreatingAsSource() {
        let prefix = "version https://git-lfs.github.com/spec/"
        for text in [
            "\(prefix)v2\noid sha256:\(hash)\nsize 1\n",
            "\(prefix)v1\noid sha256:\(hash)\nsize -1\n",
            "\(prefix)v1\noid sha256:\(hash)\nsize 01\n",
            "\(prefix)v1\noid sha256:\(hash.uppercased())\nsize 1\n",
            "\(prefix)v1\noid sha256:\(hash)\nsize 1",
            "\(prefix)v1\next-0-foo sha256:\(hash)\noid sha256:\(hash)\nsize 1\n",
            "\(prefix)v1\noid sha256:\(hash)\nsize 18446744073709551616\n",
            "\(prefix)v1\n" + String(repeating: "x", count: 1024)
        ] {
            #expect(GitLFSPointer.inspect(Data(text.utf8)) == .unsupportedPointer)
        }
    }
}
