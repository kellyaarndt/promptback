import CryptoKit
import Foundation

/// Downloads Kokoro's model files once, checks every file's size and SHA-256 against
/// KokoroManifest, and says whether they're ready.
final class KokoroModelStore: ObservableObject {
    static let shared = KokoroModelStore()

    enum State: Equatable {
        case missing
        case downloading(fraction: Double)
        case ready
        case failed(String)
    }

    @Published private(set) var state: State = .missing

    var directory: URL { Settings.supportDir.appendingPathComponent("kokoro-coreml", isDirectory: true) }
    private var marker: URL { directory.appendingPathComponent(".verified-\(KokoroManifest.version)") }

    private init() {
        state = isReady ? .ready : .missing
        if state == .missing, filesPresent { verifyInBackground() }
    }

    /// Every file exists at its expected size, but hasn't been checked yet (for example,
    /// copied in by hand). Hashing them needs no network.
    private var filesPresent: Bool {
        KokoroManifest.files.allSatisfy { f in
            let attrs = try? FileManager.default.attributesOfItem(atPath: directory.appendingPathComponent(f.path).path)
            return (attrs?[.size] as? NSNumber)?.intValue == f.size
        }
    }

    private func verifyInBackground() {
        Task.detached(priority: .utility) { [self] in
            let ok = KokoroManifest.files.allSatisfy { f in
                (try? self.fileSHA256(self.directory.appendingPathComponent(f.path))) == f.sha256
            }
            if ok { FileManager.default.createFile(atPath: self.marker.path, contents: Data()) }
            await MainActor.run { self.state = ok ? .ready : .missing }
        }
    }

    /// Files are present and were verified after download. Checks sizes rather than
    /// re-hashing 340 MB at every launch.
    var isReady: Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: marker.path) else { return false }
        return KokoroManifest.files.allSatisfy { f in
            let attrs = try? fm.attributesOfItem(atPath: directory.appendingPathComponent(f.path).path)
            return (attrs?[.size] as? NSNumber)?.intValue == f.size
        }
    }

    static var downloadSizeText: String {
        ByteCountFormatter.string(fromByteCount: Int64(KokoroManifest.totalBytes), countStyle: .file)
    }

    func download() {
        if case .downloading = state { return }
        state = .downloading(fraction: 0)
        Task.detached(priority: .utility) { [self] in
            do {
                try await self.fetchAll()
                await MainActor.run { self.state = .ready }
            } catch {
                await MainActor.run { self.state = .failed(error.localizedDescription) }
            }
        }
    }

    private func fetchAll() async throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        try? fm.removeItem(at: marker)
        let total = Double(KokoroManifest.totalBytes)
        var done = 0.0

        for f in KokoroManifest.files {
            let dest = directory.appendingPathComponent(f.path)
            if (try? fileSHA256(dest)) == f.sha256 {
                done += Double(f.size)
                continue // already have a good copy
            }
            guard let url = URL(string: f.url) else { throw StoreError.badManifest(f.path) }
            let (tmp, response) = try await URLSession.shared.download(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw StoreError.http(f.path) }
            guard try fileSHA256(tmp) == f.sha256 else {
                try? fm.removeItem(at: tmp)
                throw StoreError.checksum(f.path)
            }
            try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? fm.removeItem(at: dest)
            try fm.moveItem(at: tmp, to: dest)
            done += Double(f.size)
            let fraction = done / total
            await MainActor.run { self.state = .downloading(fraction: fraction) }
        }
        fm.createFile(atPath: marker.path, contents: Data())
    }

    private func fileSHA256(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 4 * 1_048_576), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    enum StoreError: LocalizedError {
        case badManifest(String), http(String), checksum(String)
        var errorDescription: String? {
            switch self {
            case .badManifest(let p): return "Bad download address for \(p)."
            case .http(let p): return "Couldn't download \(p). Check your connection and try again."
            case .checksum(let p): return "\(p) didn't match its expected checksum, so it wasn't used."
            }
        }
    }
}
