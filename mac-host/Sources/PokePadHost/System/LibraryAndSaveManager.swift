import AppKit
import Foundation

public struct HostLibraryItem: Codable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let console: String
    public let filePath: String
    public let coverArtBase64: String?
}

public struct HostSaveSlot: Codable, Identifiable, Sendable {
    public let slotIndex: Int
    public let gameId: String
    public let modifiedAt: Date
    public let thumbnailBase64: String?

    public var id: Int { slotIndex }
}

public final class LibraryAndSaveManager {
    private let saveExtensions: Set<String> = ["sav", "srm", "dsv", "ss0", "ss1", "ss2", "ss3", "state"]

    public init() {}

    public func buildLibraryItems(from games: [LocalGameFile], folder: URL?) -> [HostLibraryItem] {
        let coversDir = folder?.appendingPathComponent("Covers")
        return games.map { game in
            let console = Self.consoleName(forExtension: game.ext)
            var coverB64: String?
            if let coversDir {
                for ext in ["png", "jpg", "jpeg"] {
                    let candidate = coversDir.appendingPathComponent("\(game.title).\(ext)")
                    if let data = try? Data(contentsOf: candidate) {
                        coverB64 = data.base64EncodedString()
                        break
                    }
                }
            }
            return HostLibraryItem(
                id: game.id,
                title: game.title,
                console: console,
                filePath: game.fileURL.path,
                coverArtBase64: coverB64
            )
        }
    }

    public func captureWindowThumbnailBase64(image: CGImage?) -> String? {
        guard let image else { return nil }
        let rep = NSBitmapImageRep(cgImage: image)
        guard let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.6]) else {
            return nil
        }
        return jpeg.base64EncodedString()
    }

    public func backupSaveFiles(from sourceFolder: URL, to destinationFolder: URL) throws -> Int {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: sourceFolder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
            return 0
        }
        var copied = 0
        for case let fileURL as URL in enumerator {
            if saveExtensions.contains(fileURL.pathExtension.lowercased()) {
                let target = destinationFolder.appendingPathComponent(fileURL.lastPathComponent)
                if fm.fileExists(atPath: target.path) {
                    try fm.removeItem(at: target)
                }
                try fm.copyItem(at: fileURL, to: target)
                copied += 1
            }
        }
        HostLogger.shared.log("Backed up \(copied) save files to \(destinationFolder.path)")
        return copied
    }

    public static func consoleName(forExtension ext: String) -> String {
        switch ext.uppercased() {
        case "GB": return "Game Boy"
        case "GBC": return "Game Boy Color"
        case "GBA": return "GBA"
        case "NDS": return "Nintendo DS"
        case "3DS", "CIA": return "3DS"
        case "NSP", "XCI": return "Switch"
        default: return ext.uppercased()
        }
    }
}
