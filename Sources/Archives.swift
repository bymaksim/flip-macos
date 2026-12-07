import Foundation

enum Archives {
    static let available: [DragAction] = {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("flip-\(UUID())")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: directory) }
            let input = directory.appendingPathComponent("probe")
            try Data([0]).write(to: input)
            return DragAction.archives.filter { action in
                let output = directory.appendingPathComponent("probe.\(action.fileExtension)")
                return (try? create(action, files: [input], output: output)) != nil
            }
        } catch {
            return []
        }
    }()

    static func topLevel(_ files: [URL]) -> [URL] {
        let directories = Set(files.filter {
            let values = try? $0.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            return values?.isDirectory == true && values?.isSymbolicLink != true
        }.map(\.path))
        var seen = Set<URL>()
        return files.filter { file in
            guard seen.insert(file).inserted else { return false }
            // Bridged NSURLs can produce /.. when deleting a component from /.
            var parent = file.pathComponents.dropLast()
            while !parent.isEmpty {
                if directories.contains(NSString.path(withComponents: Array(parent))) { return false }
                parent.removeLast()
            }
            return true
        }
    }

    static func create(_ action: DragAction, files: [URL], output: URL, progress: OperationProgress? = nil) throws {
        guard let first = files.first else { throw ConversionError("Нет файлов для архива.") }
        var root = first.deletingLastPathComponent().pathComponents
        for file in files.dropFirst() {
            let parent = file.deletingLastPathComponent().pathComponents
            root = Array(zip(root, parent).prefix { $0 == $1 }.map(\.0))
        }
        let entries = files.map { file in
            "./" + file.pathComponents.dropFirst(root.count).joined(separator: "/")
        }

        let format: String
        switch action {
        case .zip: format = "zip"
        case .sevenZip: format = "7zip"
        case .tar, .gzipTar: format = "pax"
        default: throw ConversionError("Архиватор недоступен.")
        }
        let staging = output.deletingLastPathComponent()
        let manifest = staging.appendingPathComponent("tar-input-\(UUID())")
        let errorLog = staging.appendingPathComponent("tar-error-\(UUID())")
        defer {
            try? FileManager.default.removeItem(at: manifest)
            try? FileManager.default.removeItem(at: errorLog)
        }
        try Data((entries.joined(separator: "\0") + "\0").utf8).write(to: manifest)

        var arguments = ["-c", "--format", format, "-f", output.path,
                         "-C", NSString.path(withComponents: root), "--null", "-T", manifest.path]
        if action == .gzipTar { arguments.append("-z") }

        try Data().write(to: errorLog)
        let errorFile = try FileHandle(forWritingTo: errorLog)
        defer { try? errorFile.close() }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errorFile
        if progress != nil { try Task.checkCancellation() }
        try process.run()
        let start = ProcessInfo.processInfo.systemUptime
        while process.isRunning {
            let stopped = progress != nil ? Task.isCancelled : ProcessInfo.processInfo.systemUptime - start > 10
            if stopped {
                kill(process.processIdentifier, SIGKILL)
                throw ConversionError("Архивирование остановлено.")
            }
            let size = (try? FileManager.default.attributesOfItem(atPath: output.path)[.size] as? Int) ?? 0
            progress?.wrote(size)
            Thread.sleep(forTimeInterval: 0.15)
        }
        guard process.terminationStatus == 0 else {
            let handle = try FileHandle(forReadingFrom: errorLog)
            defer { try? handle.close() }
            let message = String(decoding: try handle.read(upToCount: 400) ?? Data(), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw ConversionError(message.isEmpty ? "Не удалось создать архив." : message)
        }
    }
}
