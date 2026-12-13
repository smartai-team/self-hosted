import XCTest
import SwiftUI
import Observation
import UIKit
import ImageIO
import UniformTypeIdentifiers
@testable import Smart_AI_Teams

@MainActor
final class SATImaginePreviewCacheTests: XCTestCase {
    private var folders: [URL] = []
    override func tearDown() { for folder in folders { try? FileManager.default.removeItem(at: folder) }; folders = []; super.tearDown() }
    private func directory() -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        folders.append(folder); return folder
    }
    private func key(_ id: String = "image", account: String = "founder", workspace: String = "one", host: String = "https://tenant.test", kind: SATImaginePreviewKey.Kind = .image) -> SATImaginePreviewKey {
        SATImaginePreviewKey(scope: .init(workspaceID: workspace, baseURL: URL(string: host), account: account), path: "/api/imagine/assets/" + id, kind: kind)
    }
    private func fixture(_ kind: SATImaginePreviewKey.Kind = .image) throws -> URL { try SATImaginePreviewFixtures.copy(kind: kind) }

    func testLargeImageIsDownsampledAndEXIFOrientationPreserved() async throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 2400, height: 1600)).image { ctx in UIColor.orange.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 2400, height: 1600)) }
        let url = directory().appendingPathExtension("jpg"); folders.append(url)
        let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image.cgImage!, [kCGImagePropertyOrientation: 6] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let result = try await SATImaginePreviewDecoder.make(url, kind: .image)
        XCTAssertLessThanOrEqual(max(result.image.size.width, result.image.size.height), 640)
        XCTAssertGreaterThan(result.image.size.height, result.image.size.width)
        XCTAssertLessThan(result.data.count, 200_000)
    }
    func testDownloadedPNGAndJPEGRetainPixelsWithTransportMP4Suffix() async throws {
        let bitmap = UIGraphicsImageRenderer(size: CGSize(width: 768, height: 1376)).image { context in
            UIColor.orange.setFill(); context.fill(CGRect(x: 0, y: 0, width: 768, height: 1376))
        }
        for data in [bitmap.pngData(), bitmap.jpegData(compressionQuality: 0.9)] {
            let url = directory().appendingPathExtension("mp4"); folders.append(url)
            try XCTUnwrap(data).write(to: url)
            let result = try await SATImaginePreviewDecoder.make(url, kind: .image)
            XCTAssertGreaterThan(result.image.size.height, result.image.size.width)
            XCTAssertLessThanOrEqual(result.image.size.height, 640)
            XCTAssertNotNil(result.image.cgImage)
        }
    }
    func testVideoProducesRealPixelsWithCorrectAspect() async throws {
        let url = try fixture(.video); defer { try? FileManager.default.removeItem(at: url) }
        let result = try await SATImaginePreviewDecoder.make(url, kind: .video)
        XCTAssertEqual(result.image.size.width / result.image.size.height, 16.0 / 9.0, accuracy: 0.02)
        XCTAssertGreaterThan(result.data.count, 1000)
        XCTAssertNotNil(result.image.cgImage)
        XCTAssertLessThanOrEqual(result.image.size.width, 640)
    }
    func testConcurrentConsumersShareOneLoadAndMemoryHitIsImmediate() async throws {
        let cache = SATImaginePreviewCache(directory: directory()); let id = key(); var loads = 0
        let load: @MainActor @Sendable () async throws -> URL = { loads += 1; try await Task.sleep(for: .milliseconds(30)); return try self.fixture() }
        async let first = cache.image(for: id, allowed: { true }, file: load)
        async let second = cache.image(for: id, allowed: { true }, file: load)
        let (a, b) = try await (first, second)
        XCTAssertEqual(loads, 1); XCTAssertTrue(a === b); XCTAssertTrue(cache.cached(id) === a)
        _ = try await cache.image(for: id, allowed: { true }, file: load); XCTAssertEqual(loads, 1)
    }
    func testDiskSurvivesCacheRecreationWithoutAnotherDownload() async throws {
        let folder = directory(); let id = key(); var loads = 0
        let load: @MainActor @Sendable () async throws -> URL = { loads += 1; return try self.fixture() }
        _ = try await SATImaginePreviewCache(directory: folder).image(for: id, allowed: { true }, file: load)
        let second = SATImaginePreviewCache(directory: folder)
        let result = try await second.image(for: id, allowed: { true }, file: load)
        XCTAssertEqual(loads, 1); XCTAssertGreaterThan(result.size.width, 0)
    }
    func testKeysSeparateAccountsWorkspacesTenantsAndFormats() async throws {
        let variants = [key(), key(account: "another"), key(workspace: "two"), key(host: "https://other.test"), key(kind: .video)]
        XCTAssertEqual(Set(variants.map(\.digest)).count, 5)
        XCTAssertEqual(key(account: "Founder"), key(account: "founder"))
        XCTAssertTrue(variants.allSatisfy { $0.digest.count == 64 && !$0.digest.contains("founder") })
        let cache = SATImaginePreviewCache(directory: directory()); var loads = 0
        for id in variants.prefix(4) { _ = try await cache.image(for: id, allowed: { true }) { loads += 1; return try self.fixture() } }
        XCTAssertEqual(loads, 4)
    }
    func testDeniedAccessCannotReadEvenAWarmCacheOrDispatchNetwork() async throws {
        let cache = SATImaginePreviewCache(directory: directory()); let id = key(); var loads = 0
        _ = try await cache.image(for: id, allowed: { true }) { loads += 1; return try self.fixture() }
        do { _ = try await cache.image(for: id, allowed: { false }) { loads += 1; return try self.fixture() }; XCTFail("Denied cached read") } catch is CancellationError { }
        XCTAssertEqual(loads, 1)
    }
    func testClearInvalidatesSuspendedLoadAndDoesNotRepopulateDisk() async throws {
        let folder = directory(); let cache = SATImaginePreviewCache(directory: folder); let id = key()
        var resume: CheckedContinuation<URL, Never>?
        let task = Task { try await cache.image(for: id, allowed: { true }) { await withCheckedContinuation { resume = $0 } } }
        while resume == nil { await Task.yield() }
        await cache.invalidate().value
        resume?.resume(returning: try fixture())
        do { _ = try await task.value; XCTFail("Stale load survived clear") } catch is CancellationError { }
        XCTAssertNil(cache.cached(id))
        XCTAssertTrue(((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).isEmpty)
    }
    func testRevokedAccessDiscardsAnInflightPreview() async throws {
        let cache = SATImaginePreviewCache(directory: directory()); let id = key()
        var allowed = true; var resume: CheckedContinuation<URL, Never>?
        let task = Task { try await cache.image(for: id, allowed: { allowed }) { await withCheckedContinuation { resume = $0 } } }
        while resume == nil { await Task.yield() }
        allowed = false; resume?.resume(returning: try fixture())
        do { _ = try await task.value; XCTFail("Revoked access returned a preview") } catch is CancellationError { }
        XCTAssertNil(cache.cached(id))
    }
    func testMountedPreviewRestartsAfterAccessRevalidation() async throws {
        let cache = SATImaginePreviewCache.shared
        await cache.invalidate().value
        let access = PreviewAccessFixture()
        let scope = SATWorkspaceScope(workspaceID: "preview-recovery", baseURL: nil, account: "fixture", preview: true)
        let path = "/api/imagine/assets/recovery"
        let id = SATImaginePreviewKey(scope: scope, path: path, kind: .image)
        var resume: CheckedContinuation<URL, Never>?
        let held = Task { try await cache.image(for: id, allowed: { access.allowed }) { await withCheckedContinuation { resume = $0 } } }
        while resume == nil { await Task.yield() }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let oldKey = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        let context = SATImagineContext(scope: scope, api: nil, allowed: { access.allowed }, denied: {})
        window.rootViewController = UIHostingController(rootView: ImaginePreviewView(path: path, kind: .image, context: context).frame(width: 180, height: 120))
        window.makeKeyAndVisible()
        defer { window.isHidden = true; oldKey?.makeKeyAndVisible() }
        try await Task.sleep(for: .milliseconds(60))
        access.allowed = false
        try await Task.sleep(for: .milliseconds(60))
        resume?.resume(returning: try fixture())
        do { _ = try await held.value; XCTFail("Interrupted preview returned") } catch is CancellationError { }
        XCTAssertNil(cache.cached(id))
        access.allowed = true
        for _ in 0..<100 {
            if cache.cached(id) != nil { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertNotNil(cache.cached(id), "The same mounted preview must restart without a tab change or manual retry")
        await cache.invalidate().value
    }
    func testCancellingOneConsumerDoesNotCancelAnother() async throws {
        let cache = SATImaginePreviewCache(directory: directory()); let id = key(); var loads = 0
        let load: @MainActor @Sendable () async throws -> URL = { loads += 1; try await Task.sleep(for: .milliseconds(100)); return try self.fixture() }
        let first = Task { try await cache.image(for: id, allowed: { true }, file: load) }
        let second = Task { try await cache.image(for: id, allowed: { true }, file: load) }
        try await Task.sleep(for: .milliseconds(20)); first.cancel()
        let image = try await second.value
        do { _ = try await first.value; XCTFail("Cancelled caller returned media") } catch is CancellationError { }
        XCTAssertEqual(loads, 1); XCTAssertNotNil(image.cgImage)
    }
    func testPreviewWorkHasAtMostTwoConcurrentDownloads() async throws {
        let cache = SATImaginePreviewCache(directory: directory()); var active = 0; var maximum = 0
        let tasks = (0..<6).map { index in Task { try await cache.image(for: key("image_\(index)"), allowed: { true }) {
            active += 1; maximum = max(maximum, active); defer { active -= 1 }
            try await Task.sleep(for: .milliseconds(20)); return try self.fixture()
        } } }
        for task in tasks { _ = try await task.value }
        XCTAssertEqual(maximum, 2); XCTAssertEqual(active, 0)
    }
    func testDiskCountByteBoundsAndExpiry() async throws {
        let folder = directory(); let disk = SATImaginePreviewDisk(directory: folder, maximumBytes: 20, count: 2, lifetime: 60)
        let now = Date()
        for index in 0..<3 { await disk.write(Data(repeating: UInt8(index), count: 9), key: "key_\(index)", created: now.addingTimeInterval(Double(index)), generation: 0) }
        let entries = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])
        XCTAssertEqual(entries.count, 2)
        XCTAssertLessThanOrEqual(try entries.reduce(0) { try $0 + ($1.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) }, 20)
        let oldest = await disk.read("key_0", generation: 0); XCTAssertNil(oldest)
        let expired = await disk.read("key_2", generation: 0, now: now.addingTimeInterval(65)); XCTAssertNil(expired)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }
    func testMemoryTTLAndLogoutClearPersistedPreviews() async throws {
        let folder = directory(); let cache = SATImaginePreviewCache(directory: folder, lifetime: 60); let id = key()
        _ = try await cache.image(for: id, allowed: { true }) { try self.fixture() }
        XCTAssertNil(cache.cached(id, now: Date().addingTimeInterval(61)))
        await cache.invalidate().value
        XCTAssertNil(cache.cached(id)); XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        var loads = 0
        _ = try await cache.image(for: id, allowed: { true }) { loads += 1; return try self.fixture() }
        XCTAssertEqual(loads, 1)
    }
    func testFailedPreviewCanBeRetried() async throws {
        let cache = SATImaginePreviewCache(directory: directory()); let id = key(); var attempts = 0
        do { _ = try await cache.image(for: id, allowed: { true }) { attempts += 1; throw APIError.decode }; XCTFail() } catch { }
        _ = try await cache.image(for: id, allowed: { true }) { attempts += 1; return try self.fixture() }
        XCTAssertEqual(attempts, 2)
    }
}

@MainActor @Observable
private final class PreviewAccessFixture {
    var allowed = true
    deinit {}
}
