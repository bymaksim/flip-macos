import AVFoundation
import Darwin
import ImageIO
import UniformTypeIdentifiers

struct ConversionError: LocalizedError {
    let errorDescription: String?

    init(_ message: String) { errorDescription = message }
}

struct ConversionResult: Sendable {
    var outputs: [URL] = []
    var failures: [String] = []
    var trashed = 0
}

enum Conversion {
    private static let imageTypes = Set(CGImageDestinationCopyTypeIdentifiers() as? [String] ?? [])

    static func actions(for files: [URL]) async -> [DragAction] {
        let archives = Archives.available
        guard !files.isEmpty else { return archives }
        var common = await conversions(for: files[0])
        for file in files.dropFirst() where !common.isEmpty {
            if Task.isCancelled { return [] }
            let compatible = await conversions(for: file)
            common.removeAll { !compatible.contains($0) }
        }
        let trash: [DragAction] = files.allSatisfy(canTrash) ? [.trash] : []
        return trash + common + archives
    }

    private static func canTrash(_ file: URL) -> Bool {
        let manager = FileManager.default
        guard file.isFileURL,
              let values = try? file.resourceValues(forKeys: [.isVolumeKey, .nameKey]),
              values.isVolume != true, manager.isDeletableFile(atPath: file.path) else { return false }
        let parent = file.deletingLastPathComponent().resolvingSymlinksInPath()
        guard !parent.pathComponents.contains(where: { $0 == ".Trash" || $0 == ".Trashes" }) else { return false }
        let physicalPath = parent.appendingPathComponent(file.lastPathComponent).path
        let trash = try? manager.url(for: .trashDirectory, in: .userDomainMask,
                                     appropriateFor: parent, create: false)
        if let trash {
            let path = trash.resolvingSymlinksInPath().path
            if physicalPath == path || physicalPath.hasPrefix(path + "/") { return false }
        }
        return true
    }

    private static func conversions(for file: URL) async -> [DragAction] {
        guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .contentTypeKey]),
              values.isRegularFile == true else { return [] }
        if let source = CGImageSourceCreateWithURL(file as CFURL, nil),
           let identifier = CGImageSourceGetType(source) as String?,
           let type = UTType(identifier), type.conforms(to: .image), CGImageSourceGetCount(source) > 0 {
            let count = CGImageSourceGetCount(source)
            return DragAction.images.filter { action in
                guard let target = action.outputType, !type.conforms(to: target) else { return false }
                if action == .pdf { return true }
                return (count == 1 || action == .tiff) && imageTypes.contains(target.identifier)
            }
        }

        guard let type = values.contentType,
              type.conforms(to: .audiovisualContent) else { return [] }
        let asset = AVURLAsset(url: file)
        if let video = try? await asset.loadTracks(withMediaType: .video), !video.isEmpty {
            var actions: [DragAction] = []
            for (action, fileType) in [(DragAction.mp4, AVFileType.mp4), (.mov, .mov)] {
                if let target = action.outputType, !type.conforms(to: target),
                   await canExport(asset, preset: AVAssetExportPresetHighestQuality, as: fileType) {
                    actions.append(action)
                }
            }
            if let audio = try? await asset.loadTracks(withMediaType: .audio), !audio.isEmpty,
               await canExport(asset, preset: AVAssetExportPresetAppleM4A, as: .m4a) {
                actions.append(.extractAudio)
            }
            return actions
        }
        guard let audio = try? await asset.loadTracks(withMediaType: .audio), !audio.isEmpty else { return [] }
        var actions: [DragAction] = []
        if !type.conforms(to: .mpeg4Audio),
           await canExport(asset, preset: AVAssetExportPresetAppleM4A, as: .m4a) {
            actions.append(.m4a)
        }
        if let input = try? AVAudioFile(forReading: file), input.length > 0 {
            actions += [DragAction.wav, .aiff, .caf].filter {
                guard let target = $0.outputType else { return false }
                return !type.conforms(to: target)
            }
        }
        return actions
    }

    private static func canExport(_ asset: AVAsset, preset: String, as type: AVFileType) async -> Bool {
        await AVAssetExportSession.compatibility(ofExportPreset: preset, with: asset, outputFileType: type)
    }

    static func run(_ action: DragAction, files: [URL], options: ConversionOptions = .init(),
                    progress: OperationProgress? = nil) async -> ConversionResult {
        let files = files.filter(\.isFileURL).map(\.standardizedFileURL)
        guard let first = files.first else {
            return ConversionResult(failures: ["Файлы недоступны."])
        }
        var result = ConversionResult()
        if action != .trash {
            do {
                try progress?.measure(files, recursive: DragAction.archives.contains(action))
            } catch {
                return result
            }
        }
        if action == .trash {
            for (index, file) in Archives.topLevel(files).enumerated() {
                if Task.isCancelled { break }
                progress?.begin(index)
                do {
                    guard canTrash(file) else { throw ConversionError("Объект нельзя переместить в Корзину.") }
                    try Task.checkCancellation()
                    var destination: NSURL?
                    try FileManager.default.trashItem(at: file, resultingItemURL: &destination)
                    result.trashed += 1
                    if let destination { result.outputs.append(destination as URL) }
                } catch {
                    result.failures.append("\(file.lastPathComponent) — \(error.localizedDescription)")
                }
            }
            return result
        }
        if DragAction.archives.contains(action) {
            do {
                guard Archives.available.contains(action) else { throw ConversionError("Архиватор недоступен.") }
                let inputs = Archives.topLevel(files)
                guard let anchor = inputs.first else { throw ConversionError("Нет файлов для архива.") }
                let folder = options.folder ?? anchor.deletingLastPathComponent()
                for input in inputs {
                    if (try? input.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                        var relationship: FileManager.URLRelationship = .other
                        try FileManager.default.getRelationship(&relationship, ofDirectoryAt: input, toItemAt: folder)
                        guard relationship == .other else {
                            throw ConversionError("Выберите папку результатов вне архивируемой папки.")
                        }
                    }
                }
                let directory = (try? first.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                let base = files.count == 1
                    ? (directory ? first.lastPathComponent : first.deletingPathExtension().lastPathComponent)
                    : "Архив FLIP"
                let output = try await save(in: folder, base: base, action: action) { staging in
                    try Archives.create(action, files: inputs, output: staging, progress: progress)
                }
                result.outputs.append(output)
            } catch {
                result.failures.append(error.localizedDescription)
            }
            return result
        }

        for (index, file) in files.enumerated() {
            if Task.isCancelled { break }
            progress?.begin(index)
            do {
                guard await conversions(for: file).contains(action) else {
                    throw ConversionError("Формат недоступен для этого файла.")
                }
                let output = try await save(in: options.folder ?? file.deletingLastPathComponent(),
                                            base: file.deletingPathExtension().lastPathComponent,
                                            action: action) {
                    try await convert(file, to: $0, action: action, quality: options.quality, progress: progress)
                }
                result.outputs.append(output)
            } catch {
                result.failures.append("\(file.lastPathComponent) — \(error.localizedDescription)")
            }
        }
        return result
    }

    private static func save(in folder: URL, base: String, action: DragAction,
                             write: (URL) async throws -> Void) async throws -> URL {
        try Task.checkCancellation()
        let staging = folder.appendingPathComponent(".flip-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: staging) }
        let temporary = staging.appendingPathComponent("output.\(action.fileExtension)")
        try await write(temporary)
        guard (try temporary.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) > 0 else {
            throw ConversionError("Кодировщик вернул пустой файл.")
        }

        for number in 1...10_000 {
            try Task.checkCancellation()
            let name = number == 1 ? base : "\(base) \(number)"
            let output = folder.appendingPathComponent("\(name).\(action.fileExtension)")
            let status = temporary.withUnsafeFileSystemRepresentation { source in
                output.withUnsafeFileSystemRepresentation { destination in
                    renamex_np(source!, destination!, UInt32(RENAME_EXCL))
                }
            }
            if status == 0 { return output }
            let code = errno
            if code != EEXIST { throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO) }
        }
        throw ConversionError("Не удалось подобрать свободное имя.")
    }

    private static func convert(_ file: URL, to output: URL, action: DragAction,
                                quality: Double, progress: OperationProgress?) async throws {
        try Task.checkCancellation()
        if DragAction.images.contains(action) {
            try convertImage(file, to: output, action: action, quality: quality, progress: progress)
        } else if [.wav, .aiff, .caf].contains(action) {
            try convertAudio(file, to: output, progress: progress)
        } else {
            let asset = AVURLAsset(url: file)
            let audioOnly = action == .m4a || action == .extractAudio
            let type: AVFileType = audioOnly ? .m4a : action == .mov ? .mov : .mp4
            let preset = audioOnly ? AVAssetExportPresetAppleM4A : AVAssetExportPresetHighestQuality
            guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
                throw ConversionError("Не удалось создать сеанс экспорта.")
            }
            let monitor = Task {
                var previous = 0.0
                for await state in session.states(updateInterval: 0.5) {
                    if case let .exporting(state) = state, state.fractionCompleted > previous {
                        previous = state.fractionCompleted
                        progress?.pulse(previous)
                    }
                }
            }
            defer { monitor.cancel() }
            try await session.export(to: output, as: type)
        }
    }

    private static func convertImage(_ file: URL, to output: URL, action: DragAction,
                                     quality: Double, progress: OperationProgress?) throws {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let type = action.outputType else { throw ConversionError("Изображение недоступно.") }
        let count = CGImageSourceGetCount(source)
        let failure = ConversionError("Не удалось записать изображение.")
        if action == .pdf {
            guard let context = CGContext(output as CFURL, mediaBox: nil, nil) else { throw failure }
            defer { context.closePDF() }
            for index in 0..<count {
                try Task.checkCancellation()
                let image = try orientedImage(source, index: index)
                var box = CGRect(x: 0, y: 0, width: image.width, height: image.height)
                context.beginPDFPage([kCGPDFContextMediaBox as String: Data(bytes: &box, count: MemoryLayout<CGRect>.size)] as CFDictionary)
                context.draw(image, in: box)
                context.endPDFPage()
                progress?.pulse(Double(index + 1) / Double(count))
            }
            return
        }

        guard let destination = CGImageDestinationCreateWithURL(output as CFURL, type.identifier as CFString, count, nil)
        else { throw failure }
        var properties: [CFString: Any] = [kCGImagePropertyOrientation: 1]
        if [.jpeg, .heic, .webp].contains(action) {
            properties[kCGImageDestinationLossyCompressionQuality] = quality
        }
        if action == .jpeg {
            properties[kCGImageDestinationBackgroundColor] = CGColor(gray: 1, alpha: 1)
        }
        for index in 0..<count {
            try Task.checkCancellation()
            let image = try orientedImage(source, index: index)
            CGImageDestinationAddImage(destination, image, properties as CFDictionary)
            progress?.pulse(Double(index + 1) / Double(count + 1))
        }
        guard CGImageDestinationFinalize(destination) else { throw failure }
    }

    private static func orientedImage(_ source: CGImageSource, index: Int) throws -> CGImage {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        let orientation = properties?[kCGImagePropertyOrientation] as? Int ?? 1
        if orientation == 1, let image = CGImageSourceCreateImageAtIndex(source, index, nil) {
            return image
        }
        let width = properties?[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = properties?[kCGImagePropertyPixelHeight] as? Int ?? 0
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(width, height)
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary) else {
            throw ConversionError("Не удалось декодировать изображение.")
        }
        return image
    }

    private static func convertAudio(_ file: URL, to output: URL, progress: OperationProgress?) throws {
        let input = try AVAudioFile(forReading: file, commonFormat: .pcmFormatFloat32, interleaved: false)
        let format = input.processingFormat
        let aiff = output.pathExtension == "aiff"
        let target = try AVAudioFile(forWriting: output, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: format.channelCount,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: !aiff,
            AVLinearPCMIsBigEndianKey: aiff
        ], commonFormat: .pcmFormatFloat32, interleaved: false)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8192) else {
            throw ConversionError("Аудиоформат недоступен.")
        }
        while input.framePosition < input.length {
            try Task.checkCancellation()
            try input.read(into: buffer)
            if buffer.frameLength == 0 { break }
            try target.write(from: buffer)
            progress?.pulse(Double(input.framePosition) / Double(input.length + 1))
        }
        guard target.framePosition > 0 else { throw ConversionError("Аудиодорожка пуста.") }
    }
}
