import AppKit
import Darwin
import ImageIO

@main
struct DragURLRegression {
    @MainActor static func main() async throws {
        let watchdog = Task.detached {
            try? await Task.sleep(for: .seconds(15))
            if !Task.isCancelled {
                fputs("Processing timed out\n", stderr)
                exit(1)
            }
        }
        defer { watchdog.cancel() }

        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent("flip-regression-\(UUID())")
        let nested = folder.appendingPathComponent("subfolder")
        try manager.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: folder) }

        let image = nested.appendingPathComponent("input.png")
        let canvas = CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
                               space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let destination = CGImageDestinationCreateWithURL(image as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, canvas.makeImage()!, nil)
        precondition(CGImageDestinationFinalize(destination))
        let original = try Data(contentsOf: image)

        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        precondition(pasteboard.writeObjects([image as NSURL, nested as NSURL]))
        let files = pasteboard.draggedFiles
        precondition(files.count == 2)
        precondition(Archives.topLevel(files).map(\.path) == [nested.path])

        let converted = await Conversion.run(.jpeg, files: [files[0]])
        precondition(converted.failures.isEmpty && converted.outputs.count == 1)
        let jpeg = CGImageSourceCreateWithURL(converted.outputs[0] as CFURL, nil)!
        precondition(CGImageSourceGetType(jpeg) as String? == "public.jpeg")
        let archive = await Conversion.run(.zip, files: files)
        precondition(archive.failures.isEmpty && archive.outputs.count == 1)
        let unchanged = try Data(contentsOf: image)
        precondition(unchanged == original)

        let trashed = await Conversion.run(.trash, files: [files[0]])
        precondition(trashed.failures.isEmpty && trashed.trashed == 1 && trashed.outputs.count == 1)
        precondition(!manager.fileExists(atPath: image.path))
        try manager.moveItem(at: trashed.outputs[0], to: image)
        let restored = try Data(contentsOf: image)
        precondition(restored == original)
        print("PASS: file URLs from AppKit, JPEG, ZIP and Trash round-trip")
    }
}
