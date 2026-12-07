import AppKit
import Carbon.HIToolbox
import CoreGraphics
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class RingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class RingDestination: NSView {
    let state: RingState
    var onSelection: ((DragAction, [URL]) -> Void)?

    init(state: RingState) {
        self.state = state
        super.init(frame: CGRect(x: 0, y: 0, width: Ring.size, height: Ring.size))
        let hosting = NSHostingView(rootView: RingView(state: state))
        hosting.frame = bounds
        hosting.autoresizingMask = [.width, .height]
        addSubview(hosting)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        Ring.sector(at: point, actions: state.actions, scale: state.scale) == nil ? nil : self
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        draggingUpdated(sender)
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let sector = target(sender)
        state.hovered = sector
        return sector == nil ? [] : .copy
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        state.hovered = nil
    }

    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        target(sender) != nil
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard let index = target(sender) else { return false }
        let files = sender.draggingPasteboard.draggedFiles
        let action = state.actions[index]
        guard !files.isEmpty else { return false }
        onSelection?(action, files)
        return true
    }

    private func target(_ sender: any NSDraggingInfo) -> Int? {
        guard state.visible, sender.draggingSourceOperationMask.contains(.copy),
              sender.draggingPasteboard.types?.contains(.fileURL) == true else { return nil }
        return Ring.sector(at: convert(sender.draggingLocation, from: nil), actions: state.actions, scale: state.scale)
    }
}

@MainActor
final class FLIP: NSObject, NSApplicationDelegate {
    private let state = RingState()
    private let notice = ConversionNotice()
    private let settings = Preferences()
    private lazy var preferences = PreferencesMenu(settings: settings)
    private var discovery: Task<Void, Never>?
    private var actionPages: [[DragAction]] = []
    private var currentPage = 0
    private var shiftWasDown = false
    private lazy var destination = RingDestination(state: state)
    private lazy var panel: RingPanel = {
        let panel = RingPanel(contentRect: destination.bounds,
                              styleMask: [.borderless, .nonactivatingPanel],
                              backing: .buffered, defer: true)
        panel.contentView = destination
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        return panel
    }()

    private let dragPasteboard = NSPasteboard(name: .drag)
    private var idleDragCount = 0
    private var activeDragCount: Int?
    private var pause: DragPause?
    private var center: CGPoint?
    private var suppressedWhileHeld = false
    private var chordWasDown = false
    private var releaseTime: TimeInterval?
    private var closingAnimation: UUID?

    private var visibilityAnimation: Animation? {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .easeInOut(duration: 0.16)
    }
    private var timer: Timer?
    private var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath",
                                     accessibilityDescription: "FLIP.")
        item.button?.toolTip = "FLIP. от bymaksim"
        let menu = NSMenu()
        menu.addItem(withTitle: "FLIP. от bymaksim", action: nil, keyEquivalent: "")
        menu.addItem(withTitle: "Меню при перетаскивании   ⌃⌥⇧", action: nil, keyEquivalent: "")
        menu.addItem(withTitle: "Ещё действия: нажмите ⇧ в центре кольца", action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        let preferencesItem = NSMenuItem(title: "Настройки", action: nil, keyEquivalent: "")
        preferencesItem.submenu = preferences.menu
        menu.addItem(preferencesItem)
        menu.addItem(withTitle: "Выйти из FLIP.", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        statusItem = item

        destination.onSelection = { [weak self] action, files in
            guard let self else { return }
            suppressUntilRelease()
            notice.start(action, files: files, options: settings.conversion)
        }
        Task.detached(priority: .utility) { _ = Archives.available }

        preferences.onPause = { [weak self] paused in
            guard let self else { return }
            statusItem?.button?.appearsDisabled = paused
            if paused {
                timer?.invalidate()
                timer = nil
                suppressUntilRelease()
            } else {
                startMonitoring()
            }
        }
        startMonitoring()
    }

    private func startMonitoring() {
        idleDragCount = dragPasteboard.changeCount
        suppressedWhileHeld = NSEvent.pressedMouseButtons & 1 != 0
        let timer = Timer(timeInterval: 1.0 / 60, target: self,
                          selector: #selector(tick), userInfo: nil, repeats: true)
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard notice.busy else { return .terminateNow }
        notice.cancel()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
    }

    @objc private func tick() {
        let held = NSEvent.pressedMouseButtons & 1 != 0
        let chord: NSEvent.ModifierFlags = [.control, .option, .shift]
        let flags = NSEvent.modifierFlags.intersection([.control, .option, .shift, .command])
        let chordDown = flags == chord
        let chordBegan = chordDown && !chordWasDown
        chordWasDown = chordDown
        let shiftDown = flags == .shift
        let shiftBegan = shiftDown && !shiftWasDown
        shiftWasDown = shiftDown

        let now = ProcessInfo.processInfo.systemUptime
        let count = dragPasteboard.changeCount
        guard held else {
            idleDragCount = count
            activeDragCount = nil
            suppressedWhileHeld = false
            pause = nil
            discovery?.cancel()
            discovery = nil

            // Give the destination time to receive the actual drop.
            if state.visible {
                if releaseTime == nil { releaseTime = now }
                if let releaseTime, now - releaseTime >= 0.04 { hide() }
            }
            return
        }

        if releaseTime != nil { hide() }
        guard !suppressedWhileHeld else { return }
        // Read Escape without installing a keyboard event handler or consuming it.
        if CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(kVK_Escape)) ||
            activeDragCount.map({ $0 != count }) == true {
            suppressUntilRelease()
            return
        }

        let cursor = NSEvent.mouseLocation
        if center == nil, activeDragCount == nil, count != idleDragCount,
           dragPasteboard.types?.contains(.fileURL) == true {
            activeDragCount = count
            discoverActions(for: dragPasteboard.draggedFiles)
            pause = DragPause(at: cursor, now: now)
        } else if pause == nil, chordBegan {
            discoverActions(for: [])
            pause = DragPause(at: cursor, now: now)
        }
        guard pause != nil else { return }

        if let center {
            if DragPause.distance(cursor, center) > Ring.diameter * state.scale / 2 + 20 {
                suppressUntilRelease()
                return
            }
            if shiftBegan, actionPages.count > 1, DragPause.distance(cursor, center) < Ring.innerRadius * state.scale {
                currentPage = (currentPage + 1) % actionPages.count
                state.actions = actionPages[currentPage]
                state.hovered = nil
            }
            let location = destination.convert(panel.convertPoint(fromScreen: cursor), from: nil)
            let overSector = Ring.sector(at: location, actions: state.actions, scale: state.scale) != nil
            if panel.ignoresMouseEvents == overSector {
                panel.ignoresMouseEvents = !overSector
            }
            if !overSector, state.hovered != nil { state.hovered = nil }
        } else if pause?.isReady(at: cursor, now: now, duration: Double(settings.delay) / 1_000) == true, !state.actions.isEmpty {
            show(at: cursor)
        }
    }

    private func discoverActions(for files: [URL]) {
        discovery?.cancel()
        state.actions = []
        discovery = Task { [weak self] in
            let work = Task.detached(priority: .userInitiated) { await Conversion.actions(for: files) }
            let actions = await withTaskCancellationHandler {
                await work.value
            } onCancel: {
                work.cancel()
            }
            guard !Task.isCancelled else { return }
            if let self { setActions(settings.trashEnabled ? actions : actions.filter { $0 != .trash }) }
        }
    }

    private func setActions(_ actions: [DragAction]) {
        let pinned: [DragAction] = actions.first == .trash ? [.trash] : []
        let choices = actions.dropFirst(pinned.count)
        let pageSize = 6 - pinned.count
        actionPages = stride(from: 0, to: choices.count, by: pageSize).map {
            pinned + choices.dropFirst($0).prefix(pageSize)
        }
        currentPage = 0
        state.actions = actionPages.first ?? pinned
    }

    private func show(at cursor: CGPoint) {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(cursor) }) else { return }
        let bounds = screen.visibleFrame
        state.scale = CGFloat(settings.diameter) / Ring.diameter
        let half = Ring.size * state.scale / 2
        panel.setContentSize(NSSize(width: half * 2, height: half * 2))
        let center = CGPoint(x: min(max(cursor.x, bounds.minX + half), bounds.maxX - half),
                             y: min(max(cursor.y, bounds.minY + half), bounds.maxY - half))
        self.center = center
        panel.setFrameOrigin(CGPoint(x: center.x - half, y: center.y - half))
        closingAnimation = nil
        panel.orderFrontRegardless()
        withAnimation(visibilityAnimation) { state.visible = true }
    }

    private func suppressUntilRelease() {
        suppressedWhileHeld = true
        discovery?.cancel()
        discovery = nil
        pause = nil
        hide()
    }

    private func hide() {
        releaseTime = nil
        center = nil
        guard state.visible else { return }
        panel.ignoresMouseEvents = true
        state.hovered = nil

        let animation = UUID()
        closingAnimation = animation
        withAnimation(visibilityAnimation, completionCriteria: .removed) {
            state.visible = false
        } completion: { [weak self] in
            guard let self, closingAnimation == animation else { return }
            closingAnimation = nil
            panel.orderOut(nil)
        }
    }
}

@main
struct FLIPApp {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = FLIP()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
