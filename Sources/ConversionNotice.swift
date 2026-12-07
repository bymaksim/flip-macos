import AppKit
import SwiftUI

@MainActor
final class ConversionNotice: ObservableObject {
    @Published private(set) var title = "Обработка файлов"
    @Published private(set) var detail = ""
    @Published private(set) var busy = false
    @Published private(set) var hasErrors = false
    @Published private(set) var outputs: [URL] = []

    @Published private(set) var progress: Double?

    private struct Job {
        let work: Task<ConversionResult, Never>
        let progress: OperationProgress
    }

    private var jobs: [UUID: Job] = [:]
    private var failures: [String] = []
    private var trashed = 0
    private var onlyTrash = false
    @Published private(set) var cancelled = false
    private var monitor: Task<Void, Never>?
    private var dismissal: Task<Void, Never>?
    private lazy var panel: RingPanel = {
        let panel = RingPanel(contentRect: CGRect(x: 0, y: 0, width: 330, height: 116),
                              styleMask: [.borderless, .nonactivatingPanel],
                              backing: .buffered, defer: true)
        panel.contentView = NoticeHostingView(rootView: NoticeView(notice: self))
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        return panel
    }()

    func start(_ action: DragAction, files: [URL], options: ConversionOptions = .init()) {
        dismissal?.cancel()
        if jobs.isEmpty {
            outputs = []
            failures = []
            trashed = 0
            onlyTrash = true
            cancelled = false
        }
        onlyTrash = onlyTrash && action == .trash
        busy = true
        hasErrors = false
        title = onlyTrash ? "Перемещение в Корзину" : "Обработка файлов"
        detail = jobs.isEmpty ? "\(action.rawValue) · Файлов: \(files.count)" : "Операций: \(jobs.count + 1)"
        progress = nil
        show()

        let id = UUID()
        let status = OperationProgress(count: DragAction.archives.contains(action) ? 1 : files.count)
        let work = Task.detached(priority: .userInitiated) {
            await Conversion.run(action, files: files, options: options, progress: status)
        }
        jobs[id] = Job(work: work, progress: status)
        Task { [weak self] in self?.finish(id, result: await work.value) }
        if monitor == nil {
            monitor = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(500))
                    guard !Task.isCancelled, let self else { return }
                    refreshProgress()
                }
            }
        }
    }

    private func refreshProgress() {
        let snapshots = jobs.mapValues { $0.progress.snapshot() }
        for (id, value) in snapshots where value.timedOut {
            jobs[id]?.work.cancel()
            finish(id, result: ConversionResult(failures: ["Превышено время обработки."]))
        }
        let current = snapshots.filter { jobs[$0.key] != nil }.values
        let fractions = current.compactMap(\.fraction)
        if !current.isEmpty {
            progress = fractions.isEmpty ? nil : fractions.reduce(0, +) / Double(current.count)
            if current.count == 1, let bytes = current.first?.bytesWritten, bytes > 0 {
                detail = "Записано: " + ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
            }
        }
    }

    func cancel() {
        guard busy else { return }
        cancelled = true
        for id in Array(jobs.keys) {
            jobs[id]?.work.cancel()
            finish(id, result: .init())
        }
    }

    private func finish(_ id: UUID, result: ConversionResult) {
        guard jobs.removeValue(forKey: id) != nil else { return }
        outputs += result.outputs
        failures += result.failures
        trashed += result.trashed
        if !jobs.isEmpty {
            detail = "Осталось операций: \(jobs.count)"
            return
        }

        monitor?.cancel()
        monitor = nil
        busy = false
        progress = nil
        hasErrors = !failures.isEmpty
        if cancelled {
            title = "Обработка отменена"
            detail = outputs.isEmpty ? "" : "Готовые файлы доступны в Finder"
        } else if hasErrors {
            let completed = onlyTrash ? trashed : outputs.count
            title = completed == 0 ? "Не удалось обработать файлы" : "Обработано частично · \(completed)"
            detail = failures.first ?? ""
        } else if onlyTrash {
            title = "В Корзине · \(trashed)"
            detail = outputs.count == 1 ? outputs[0].lastPathComponent : ""
        } else {
            title = outputs.count == 1 ? "Файл готов" : "Готово файлов: \(outputs.count)"
            detail = outputs.count == 1 ? outputs[0].lastPathComponent : ""
        }
        show()
        scheduleDismissal()
    }

    private func scheduleDismissal() {
        dismissal = Task {
            try? await Task.sleep(for: .seconds(hasErrors ? 14 : 8))
            if !Task.isCancelled { close() }
        }
    }

    func reveal() {
        NSWorkspace.shared.activateFileViewerSelecting(outputs)
        close()
    }

    func close() {
        dismissal?.cancel()
        panel.orderOut(nil)
    }

    private func show() {
        if !panel.isVisible {
            let cursor = NSEvent.mouseLocation
            guard let screen = NSScreen.screens.first(where: { $0.frame.contains(cursor) }) ?? NSScreen.main else { return }
            let bounds = screen.visibleFrame
            panel.setFrameOrigin(CGPoint(x: bounds.maxX - panel.frame.width - 16,
                                         y: bounds.maxY - panel.frame.height - 16))
        }
        panel.orderFrontRegardless()
    }
}

private final class NoticeHostingView: NSHostingView<NoticeView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct NoticeView: View {
    @ObservedObject var notice: ConversionNotice

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Group {
                Image(systemName: notice.busy ? "arrow.triangle.2.circlepath" :
                        notice.hasErrors ? "exclamationmark.circle" : notice.cancelled ? "stop.circle" : "checkmark.circle")
            }
            .frame(width: 20, height: 20)
            VStack(alignment: .leading, spacing: 6) {
                Text(notice.title).font(.system(size: 13, weight: .semibold))
                if !notice.detail.isEmpty {
                    Text(notice.detail).font(.system(size: 12)).lineLimit(2).help(notice.detail)
                }
                if notice.busy {
                    Group {
                        if let progress = notice.progress {
                            ProgressView(value: progress)
                        } else {
                            ProgressView()
                        }
                    }
                    .progressViewStyle(.linear)
                    .controlSize(.small)
                    Button("Отменить", action: notice.cancel).controlSize(.small)
                } else if !notice.outputs.isEmpty {
                    Button("Показать в Finder", action: notice.reveal)
                        .controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: notice.close) { Image(systemName: "xmark") }
                .buttonStyle(.plain)
                .accessibilityLabel("Закрыть")
        }
        .padding(14)
        .frame(width: 310)
        .foregroundStyle(Color(red: 244 / 255, green: 235 / 255, blue: 221 / 255))
        .background { glass }
        .frame(width: 330, height: 116)
    }

    @ViewBuilder private var glass: some View {
        let shape = RoundedRectangle(cornerRadius: 19)
        let tint = Color(red: 72 / 255, green: 28 / 255, blue: 41 / 255)
        if #available(macOS 26, *) {
            shape.fill(tint.opacity(0.52))
                .glassEffect(.regular.tint(tint.opacity(0.65)), in: shape)
        } else {
            shape.fill(.regularMaterial).overlay(shape.fill(tint.opacity(0.82)))
        }
    }
}
