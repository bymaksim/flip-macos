import AppKit
import ServiceManagement

struct ConversionOptions: Sendable {
    var quality = 0.96
    var folder: URL?
}

struct Preferences {
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    var delay: Int {
        get { defaults.object(forKey: "menuDelay") as? Int ?? 90 }
        nonmutating set { defaults.set(newValue, forKey: "menuDelay") }
    }

    var diameter: Int {
        get { defaults.object(forKey: "menuDiameter") as? Int ?? 240 }
        nonmutating set { defaults.set(newValue, forKey: "menuDiameter") }
    }

    var quality: Int {
        get { defaults.object(forKey: "imageQuality") as? Int ?? 96 }
        nonmutating set { defaults.set(newValue, forKey: "imageQuality") }
    }

    var folder: URL? {
        get { defaults.url(forKey: "outputFolder") }
        nonmutating set { defaults.set(newValue, forKey: "outputFolder") }
    }

    var trashEnabled: Bool {
        get { defaults.object(forKey: "trashEnabled") as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: "trashEnabled") }
    }

    var conversion: ConversionOptions {
        ConversionOptions(quality: Double(quality) / 100, folder: folder)
    }
}

@MainActor
final class PreferencesMenu: NSObject, NSMenuDelegate {
    private let settings: Preferences
    private(set) var paused = false
    var onPause: ((Bool) -> Void)?
    let menu = NSMenu(title: "Настройки")
    private var folderPicker: NSOpenPanel?

    init(settings: Preferences) {
        self.settings = settings
        super.init()
        menu.delegate = self
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let login = SMAppService.mainApp.status
        let loginItem = add("Автозапуск", to: menu) { [weak self] in self?.toggleLogin() }
        loginItem.state = login == .enabled ? .on : login == .requiresApproval ? .mixed : .off
        if login == .requiresApproval {
            add("Разрешить в системных настройках", to: menu) { SMAppService.openSystemSettingsLoginItems() }
        }
        choices("Задержка появления", values: [50, 90, 150, 300, 600], current: settings.delay,
                unit: "мс") { [settings] in settings.delay = $0 }
        choices("Диаметр кольца", values: [200, 240, 280, 320], current: settings.diameter,
                unit: "pt") { [settings] in settings.diameter = $0 }
        choices("Качество изображений", values: [75, 85, 96, 100], current: settings.quality,
                unit: "%") { [settings] in settings.quality = $0 }

        let folders = NSMenu()
        add("Рядом с оригиналами", to: folders) { [settings] in settings.folder = nil }
            .state = settings.folder == nil ? .on : .off
        if let folder = settings.folder {
            add(folder.lastPathComponent, to: folders) {
                NSWorkspace.shared.activateFileViewerSelecting([folder])
            }.state = .on
        }
        add("Выбрать папку…", to: folders) { [weak self] in self?.chooseFolder() }
        addSubmenu("Папка результатов", folders)

        add("Сектор «В корзину»", to: menu) { [settings] in settings.trashEnabled.toggle() }
            .state = settings.trashEnabled ? .on : .off
        add("Временно отключить FLIP.", to: menu) { [weak self] in
            guard let self else { return }
            paused.toggle()
            onPause?(paused)
        }.state = paused ? .on : .off
    }

    private func choices(_ title: String, values: [Int], current: Int, unit: String,
                         change: @escaping (Int) -> Void) {
        let options = NSMenu()
        for value in values {
            add("\(value) \(unit)", to: options) { change(value) }.state = value == current ? .on : .off
        }
        addSubmenu(title, options)
    }

    private func addSubmenu(_ title: String, _ submenu: NSMenu) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = submenu
        menu.addItem(item)
    }

    @discardableResult
    private func add(_ title: String, to menu: NSMenu, action: @escaping () -> Void) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(select(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = action
        menu.addItem(item)
        return item
    }

    @objc private func select(_ sender: NSMenuItem) {
        (sender.representedObject as? () -> Void)?()
    }

    private func toggleLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled || service.status == .requiresApproval {
                try service.unregister()
            } else {
                try service.register()
            }
        } catch {
            let alert = NSAlert(error: error)
            alert.messageText = "Не удалось изменить автозапуск FLIP."
            NSApp.activate()
            alert.runModal()
        }
    }

    private func chooseFolder() {
        guard folderPicker == nil else { return }
        let picker = NSOpenPanel()
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.canCreateDirectories = true
        picker.directoryURL = settings.folder
        picker.prompt = "Выбрать"
        folderPicker = picker
        NSApp.activate()
        picker.begin { [weak self] response in
            guard let self else { return }
            if response == .OK { settings.folder = picker.url }
            folderPicker = nil
        }
    }
}
