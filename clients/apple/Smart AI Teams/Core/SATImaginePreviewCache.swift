import AVFoundation
import CryptoKit
import ImageIO
import UIKit

/// Only small, decoded previews are retained; original media files are removed after decoding.
/// The opaque key separates tenant, workspace, account, demo data and media format.
struct SATImaginePreviewKey: Hashable, Sendable {
    enum Kind: String, Sendable { case image, video }
    let digest: String
    let kind: Kind
    init(scope: SATWorkspaceScope, path: String, kind: Kind) {
        self.kind = kind
        let parts = ["preview-v1", scope.account ?? "", scope.workspaceID ?? "", scope.baseURL?.absoluteString ?? "", String(scope.preview), path, kind.rawValue]
        let bytes = (try? JSONEncoder().encode(parts)) ?? Data()
        digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }
}

@MainActor
final class SATImaginePreviewCache {
    static let shared = SATImaginePreviewCache()
    // Avoid the isolated implicit-deinit runtime trap in the current Simulator toolchain.
    deinit {}
    private final class MemoryEntry {
        deinit {}
        let image: UIImage
        let created: Date
        init(_ image: UIImage, created: Date) { self.image = image; self.created = created }
    }
    private struct Flight {
        let id: UUID
        let task: Task<UIImage, Error>
        var subscribers: Set<UUID>
    }
    private let memory = NSCache<NSString, MemoryEntry>()
    private let disk: SATImaginePreviewDisk
    private let lifetime: TimeInterval
    private var generation = 0
    private var flights: [SATImaginePreviewKey: Flight] = [:]
    private var active = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(directory: URL? = nil, memoryBytes: Int = 24 * 1024 * 1024, diskBytes: Int = 40 * 1024 * 1024, count: Int = 120, lifetime: TimeInterval = 24 * 3600) {
        self.lifetime = lifetime
        memory.totalCostLimit = memoryBytes
        memory.countLimit = count
        let folder = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("ImaginePreviews-v1", isDirectory: true)
        disk = SATImaginePreviewDisk(directory: folder, maximumBytes: diskBytes, count: count, lifetime: lifetime)
    }

    /// Synchronous memory hits render on the first frame, without another placeholder flash.
    func cached(_ key: SATImaginePreviewKey, now: Date = Date()) -> UIImage? {
        guard let entry = memory.object(forKey: key.digest as NSString) else { return nil }
        guard now.timeIntervalSince(entry.created) < lifetime else { memory.removeObject(forKey: key.digest as NSString); return nil }
        return entry.image
    }

    func image(for key: SATImaginePreviewKey, allowed: @escaping @MainActor () -> Bool, file: @escaping @MainActor () async throws -> URL) async throws -> UIImage {
        try Task.checkCancellation()
        guard allowed() else { throw CancellationError() }
        if let image = cached(key) { return image }
        let subscriber = UUID()
        let flight: Flight
        if var existing = flights[key] {
            existing.subscribers.insert(subscriber); flights[key] = existing; flight = existing
        } else {
            let epoch = generation
            let id = UUID()
            let task = Task { @MainActor in
                await acquire()
                defer { release() }
                try Task.checkCancellation()
                guard allowed(), epoch == generation else { throw CancellationError() }
                let image: UIImage
                let created: Date
                if let entry = await disk.read(key.digest, generation: epoch), let decoded = await SATImaginePreviewDecoder.stillData(entry.data) {
                    image = decoded; created = entry.created
                } else {
                    guard allowed(), epoch == generation else { throw CancellationError() }
                    let url = try await file()
                    defer { try? FileManager.default.removeItem(at: url) }
                    try Task.checkCancellation()
                    guard allowed(), epoch == generation else { throw CancellationError() }
                    let result = try await SATImaginePreviewDecoder.make(url, kind: key.kind)
                    try Task.checkCancellation()
                    guard allowed(), epoch == generation else { throw CancellationError() }
                    image = result.image; created = Date()
                    await disk.write(result.data, key: key.digest, created: created, generation: epoch)
                }
                try Task.checkCancellation()
                guard allowed(), epoch == generation else { throw CancellationError() }
                memory.setObject(MemoryEntry(image, created: created), forKey: key.digest as NSString, cost: image.cgImage.map { $0.bytesPerRow * $0.height } ?? 640 * 640 * 4)
                return image
            }
            flight = Flight(id: id, task: task, subscribers: [subscriber]); flights[key] = flight
        }
        defer { unsubscribe(key, id: flight.id, subscriber: subscriber) }
        let image = try await withTaskCancellationHandler {
            try await flight.task.value
        } onCancel: {
            Task { @MainActor in self.unsubscribe(key, id: flight.id, subscriber: subscriber) }
        }
        try Task.checkCancellation()
        guard allowed() else { throw CancellationError() }
        return image
    }

    private func unsubscribe(_ key: SATImaginePreviewKey, id: UUID, subscriber: UUID) {
        guard var entry = flights[key], entry.id == id else { return }
        entry.subscribers.remove(subscriber)
        if entry.subscribers.isEmpty { entry.task.cancel(); flights[key] = nil }
        else { flights[key] = entry }
    }
    private func acquire() async {
        if active < 2 { active += 1; return }
        await withCheckedContinuation { waiting.append($0) }
    }
    private func release() {
        if waiting.isEmpty { active -= 1 } else { waiting.removeFirst().resume() }
    }
    /// Invalidate synchronously before any suspended loader can repopulate memory or disk.
    @discardableResult func invalidate() -> Task<Void, Never> {
        generation += 1
        let epoch = generation
        memory.removeAllObjects()
        for flight in flights.values { flight.task.cancel() }
        flights.removeAll()
        return Task { await disk.reset(generation: epoch) }
    }
}

actor SATImaginePreviewDisk {
    struct Entry: Sendable { let data: Data; let created: Date }
    let directory: URL
    private let maximumBytes: Int
    private let count: Int
    private let lifetime: TimeInterval
    private var generation = 0
    init(directory: URL, maximumBytes: Int, count: Int, lifetime: TimeInterval) {
        self.directory = directory; self.maximumBytes = maximumBytes; self.count = count; self.lifetime = lifetime
    }
    func read(_ key: String, generation: Int, now: Date = Date()) -> Entry? {
        guard generation == self.generation else { return nil }
        prune(now: now)
        let url = directory.appendingPathComponent(key + ".jpg")
        guard let values = try? url.resourceValues(forKeys: [.creationDateKey, .fileSizeKey]),
              let created = values.creationDate, now.timeIntervalSince(created) < lifetime,
              let size = values.fileSize, size <= maximumBytes,
              let data = try? Data(contentsOf: url) else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: url.path)
        return Entry(data: data, created: created)
    }
    func write(_ data: Data, key: String, created: Date, generation: Int) {
        guard generation == self.generation, data.count <= maximumBytes else { return }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
            var folder = directory; var excluded = URLResourceValues(); excluded.isExcludedFromBackup = true; try folder.setResourceValues(excluded)
            let url = directory.appendingPathComponent(key + ".jpg")
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            try FileManager.default.setAttributes([.creationDate: created, .modificationDate: created], ofItemAtPath: url.path)
            prune(now: created)
        } catch { /* A cache write is optional; the decoded preview remains usable. */ }
    }
    func reset(generation: Int) {
        guard generation > self.generation else { return }
        self.generation = generation
        try? FileManager.default.removeItem(at: directory)
    }
    private func prune(now: Date) {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.creationDateKey, .contentModificationDateKey, .fileSizeKey])) ?? []
        var retained: [(URL, Date, Int)] = []
        for file in files {
            guard file.pathExtension == "jpg", let values = try? file.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey, .fileSizeKey]), let created = values.creationDate, now.timeIntervalSince(created) < lifetime, let size = values.fileSize else { try? FileManager.default.removeItem(at: file); continue }
            retained.append((file, values.contentModificationDate ?? created, size))
        }
        retained.sort { $0.1 > $1.1 }
        var bytes = 0
        for (index, file) in retained.enumerated() {
            bytes += file.2
            if index >= count || bytes > maximumBytes { try? FileManager.default.removeItem(at: file.0) }
        }
    }
}

enum SATImaginePreviewDecoder {
    struct Result: Sendable { let image: UIImage; let data: Data }
    nonisolated static func stillData(_ data: Data) async -> UIImage? {
        await Task.detached(priority: .utility) { UIImage(data: data)?.preparingForDisplay() }.value
    }
    nonisolated static func make(_ url: URL, kind: SATImaginePreviewKey.Kind) async throws -> Result {
        try await Task.detached(priority: .utility) {
            try Task.checkCancellation()
            let image: UIImage
            if kind == .video {
                let asset = AVURLAsset(url: url)
                let duration = try await asset.load(.duration)
                let generator = AVAssetImageGenerator(asset: asset)
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: 640, height: 640)
                generator.requestedTimeToleranceBefore = .zero
                generator.requestedTimeToleranceAfter = .zero
                // Avoid an empty opening frame, while supporting very short clips.
                let seconds = duration.seconds.isFinite ? min(0.15, max(0, duration.seconds / 2)) : 0
                let frame = try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
                image = UIImage(cgImage: frame)
            } else {
                guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
                      let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 640, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else { throw APIError.decode }
                image = UIImage(cgImage: thumbnail)
            }
            guard let data = image.jpegData(compressionQuality: 0.84) else { throw APIError.decode }
            return Result(image: image, data: data)
        }.value
    }
}
