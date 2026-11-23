import Foundation
import CryptoKit
import Compression

public enum StegoError: Error, Sendable {
    case invalidKey, sizeLimit, invalidContainer, unsupportedVersion, invalidCarrier, duplicatePayload, missingPayload
}

/// Confution-owned v1 format, not compatible with the reference application.
/// Header (magic/version/algorithm) is authenticated with AES-256-GCM.
public enum StegoContainer {
    public static let maxPayloadBytes = 8 * 1024 * 1024
    private static let header = Data("CFSTEG01".utf8) + Data([1, 1])

    public static func generateKey() -> Data {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }

    public static func seal(_ payload: Data, key: Data) throws -> Data {
        guard key.count == 32 else { throw StegoError.invalidKey }
        guard payload.count <= maxPayloadBytes else { throw StegoError.sizeLimit }
        // Encrypted inner frame: codec byte + exact original size + body. Size
        // is authenticated before decompression and never trusted for allocation
        // beyond the fixed plaintext ceiling.
        var packed = payload
        var codec: UInt8 = 0
        if !payload.isEmpty {
            var destination = [UInt8](repeating: 0, count: payload.count)
            let count = payload.withUnsafeBytes { bytes in
                compression_encode_buffer(&destination, destination.count, bytes.bindMemory(to: UInt8.self).baseAddress!, payload.count, nil, COMPRESSION_LZFSE)
            }
            if count > 0, count < payload.count { packed = Data(destination.prefix(count)); codec = 1 }
        }
        let size = UInt32(payload.count)
        let frame = Data([codec, UInt8(size >> 24), UInt8(truncatingIfNeeded: size >> 16), UInt8(truncatingIfNeeded: size >> 8), UInt8(truncatingIfNeeded: size)]) + packed
        let box = try AES.GCM.seal(frame, using: SymmetricKey(data: key), authenticating: header)
        guard let combined = box.combined else { throw StegoError.invalidContainer }
        return header + combined
    }

    public static func open(_ container: Data, key: Data) throws -> Data {
        guard key.count == 32 else { throw StegoError.invalidKey }
        guard container.count >= 43, container.count <= maxPayloadBytes + 43 else { throw StegoError.sizeLimit }
        guard container.prefix(8) == header.prefix(8) else { throw StegoError.invalidContainer }
        guard container.prefix(10) == header else { throw StegoError.unsupportedVersion }
        let box = try AES.GCM.SealedBox(combined: container.dropFirst(10))
        let frame = try AES.GCM.open(box, using: SymmetricKey(data: key), authenticating: header)
        guard frame.count >= 5 else { throw StegoError.invalidContainer }
        let size = Int(frame[1..<5].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) })
        guard size <= maxPayloadBytes else { throw StegoError.sizeLimit }
        let body = Data(frame.dropFirst(5))
        if frame[0] == 0 {
            guard body.count == size else { throw StegoError.invalidContainer }
            return body
        }
        guard frame[0] == 1, size > 0, !body.isEmpty else { throw StegoError.invalidContainer }
        var output = [UInt8](repeating: 0, count: size + 1)
        let decoded = body.withUnsafeBytes { bytes in
            compression_decode_buffer(&output, output.count, bytes.bindMemory(to: UInt8.self).baseAddress!, body.count, nil, COMPRESSION_LZFSE)
        }
        guard decoded == size else { throw StegoError.invalidContainer }
        return Data(output.prefix(decoded))
    }
}
