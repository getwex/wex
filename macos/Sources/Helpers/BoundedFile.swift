#if os(macOS)
import Darwin
import Foundation

enum BoundedFile {
    static func read(_ url: URL, limit: Int) -> Data? {
        let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size <= limit else { return nil }
        var result = Data()
        do {
            while let bytes = try file.read(upToCount: min(65536, limit + 1 - result.count)), !bytes.isEmpty {
                result.append(bytes)
                guard result.count <= limit else { return nil }
            }
            return result
        } catch {
            return nil
        }
    }
}
#endif
