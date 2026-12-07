import AppKit
import UniformTypeIdentifiers

enum DragAction: String, Sendable {
    case png = "PNG", jpeg = "JPEG", heic = "HEIC", tiff = "TIFF", webp = "WebP", bmp = "BMP", pdf = "PDF"
    case mp4 = "MP4", mov = "MOV", extractAudio = "Аудио M4A"
    case m4a = "M4A", wav = "WAV", aiff = "AIFF", caf = "CAF"
    case zip = "ZIP", sevenZip = "7z", tar = "TAR", gzipTar = "TAR.GZ"

    case trash = "В корзину"

    static let images: [Self] = [.png, .jpeg, .heic, .tiff, .webp, .bmp, .pdf]
    static let archives: [Self] = [.zip, .sevenZip, .tar, .gzipTar]

    var outputType: UTType? {
        switch self {
        case .png: .png
        case .jpeg: .jpeg
        case .heic: .heic
        case .tiff: .tiff
        case .webp: .webP
        case .bmp: .bmp
        case .pdf: .pdf
        case .mp4: .mpeg4Movie
        case .mov: .quickTimeMovie
        case .m4a, .extractAudio: .mpeg4Audio
        case .wav: .wav
        case .aiff: .aiff
        case .caf: UTType(filenameExtension: "caf")
        default: nil
        }
    }

    var fileExtension: String {
        switch self {
        case .extractAudio: "m4a"
        case .jpeg: "jpg"
        default: rawValue.lowercased()
        }
    }
}

struct DragPause {
    static let tolerance: CGFloat = 8
    static let duration: TimeInterval = 0.090

    private var anchor: CGPoint
    private var started: TimeInterval

    init(at point: CGPoint, now: TimeInterval) {
        anchor = point
        started = now
    }

    mutating func isReady(at point: CGPoint, now: TimeInterval, duration: TimeInterval = Self.duration) -> Bool {
        if Self.distance(point, anchor) > Self.tolerance {
            self = Self(at: point, now: now)
        }
        return now - started >= duration
    }

    static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }
}

extension NSPasteboard {
    var draggedFiles: [URL] {
        readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }
}
