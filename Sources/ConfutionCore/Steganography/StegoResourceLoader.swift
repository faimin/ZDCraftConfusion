import Foundation
import Darwin

/// Companion runtime entry point. The caller supplies a raw 256-bit key from
/// its own key management; keys are never embedded in PNGs or generated code.
public enum StegoResourceLoader {
    public static func load(from url: URL, key: Data) throws -> Data {
        let data = try readRegularFile(from: url, maxBytes: PNGCarrier.maxCarrierBytes)
        return try StegoContainer.open(PNGCarrier.extract(from: data), key: key)
    }

    public static func readRegularFile(from url: URL, maxBytes: Int) throws -> Data {
        guard maxBytes > 0, maxBytes <= PNGCarrier.maxCarrierBytes else { throw StegoError.sizeLimit }
        guard url.isFileURL else { throw StegoError.invalidCarrier }
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw StegoError.invalidCarrier }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
              info.st_size >= 0, info.st_size <= maxBytes else {
            Darwin.close(fd)
            throw StegoError.invalidCarrier
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: maxBytes + 1) ?? Data()
        guard data.count <= maxBytes else { throw StegoError.sizeLimit }
        return data
    }
}
