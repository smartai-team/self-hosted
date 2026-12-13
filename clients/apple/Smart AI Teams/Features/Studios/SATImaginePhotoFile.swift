import Foundation
import CoreTransferable
import UniformTypeIdentifiers
import ImageIO

struct SATImaginePhotoFile: Transferable {
    let url: URL
    nonisolated init(url: URL) { self.url = url }
    nonisolated static func validateSource(_ url: URL) throws {
        let size = (try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
        guard size > 0, size <= 32 * 1024 * 1024 else {
            throw NSError(domain: "SATPhoto", code: 413, userInfo: [NSLocalizedDescriptionKey: "Choose a photo under 32 MB."])
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= 30000, height <= 30000, width * height <= 120_000_000 else {
            throw NSError(domain: "SATPhoto", code: 400, userInfo: [NSLocalizedDescriptionKey: "Choose a smaller, readable image."])
        }
    }
    nonisolated static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            try validateSource(received.file)
            let copy = FileManager.default.temporaryDirectory.appendingPathComponent("sat-photo-" + UUID().uuidString)
            do {
                try FileManager.default.copyItem(at: received.file, to: copy)
                try validateSource(copy)
                try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: copy.path)
                return SATImaginePhotoFile(url: copy)
            } catch { try? FileManager.default.removeItem(at: copy); throw error }
        }
    }
}
