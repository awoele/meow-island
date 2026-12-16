import AppKit

final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, key: String = "", checked: Bool = false, enabled: Bool = true, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: key)
        target = self
        state = checked ? .on : .off
        isEnabled = enabled
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    @objc private func fire() { handler() }
}

@MainActor
final class StatusMenuController: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let settings: SettingsStore
    private let pet: PetController
    private let openSettings: () -> Void

    init(settings: SettingsStore, pet: PetController, openSettings: @escaping () -> Void) {
        self.settings = settings
        self.pet = pet
        self.openSettings = openSettings
        super.init()
        let image = NSImage(systemSymbolName: "pawprint.fill", accessibilityDescription: "喵岛")
        image?.isTemplate = true
        item.button?.image = image
        item.button?.toolTip = "喵岛"
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        item.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let name = settings.petName.isEmpty ? "我的小猫" : settings.petName
        menu.addItem(ClosureMenuItem("\(name) · \(pet.state.title)", enabled: false) {})
        menu.addItem(ClosureMenuItem("当前软件：\(pet.appName)", enabled: false) {})
        menu.addItem(.separator())
        let desk = DesktopPetController.shared
        if desk.isOut {
            menu.addItem(ClosureMenuItem("叫\(name)回小岛") { desk.callHome() })
            let toys = NSMenu()
            toys.autoenablesItems = false
            for toy in DeskToy.allCases {
                toys.addItem(ClosureMenuItem(toy.title, checked: desk.activeToys.contains(toy)) { desk.toggleToy(toy) })
            }
            let toyItem = NSMenuItem(title: "扔个玩具", action: nil, keyEquivalent: "")
            toyItem.submenu = toys
            menu.addItem(toyItem)
            menu.addItem(ClosureMenuItem("跟着鼠标走", checked: desk.followsCursor) { desk.toggleFollow() })
        } else {
            menu.addItem(ClosureMenuItem("带\(name)出来玩") { desk.comeOut() })
        }
        menu.addItem(.separator())

        menu.addItem(ClosureMenuItem("暂停自动切换", checked: settings.paused) { [weak self] in
            self?.settings.paused.toggle()
        })

        let pinItem = NSMenuItem(title: "固定形态", action: nil, keyEquivalent: "")
        let pinMenu = NSMenu()
        pinMenu.autoenablesItems = false
        pinMenu.addItem(ClosureMenuItem("自动跟随软件", checked: settings.pinned == nil) { [weak self] in
            self?.settings.pinnedRaw = ""
        })
        pinMenu.addItem(.separator())
        for state in PetState.allCases {
            pinMenu.addItem(ClosureMenuItem(state.title, checked: settings.pinned == state) { [weak self] in
                self?.settings.pinnedRaw = state.rawValue
            })
        }
        pinItem.submenu = pinMenu
        menu.addItem(pinItem)

        if let bundleID = pet.bundleID {
            let appName = pet.appName
            let ruleItem = NSMenuItem(title: "把「\(appName)」设为", action: nil, keyEquivalent: "")
            let ruleMenu = NSMenu()
            ruleMenu.autoenablesItems = false
            let current = settings.customRules[bundleID]
            for state in PetState.allCases {
                ruleMenu.addItem(ClosureMenuItem(state.title, checked: current == state.rawValue) { [weak self] in
                    self?.settings.setRule(bundleID: bundleID, name: appName, state: state)
                })
            }
            ruleMenu.addItem(.separator())
            ruleMenu.addItem(ClosureMenuItem("使用内置规则", enabled: current != nil) { [weak self] in
                self?.settings.removeRule(bundleID: bundleID)
            })
            ruleItem.submenu = ruleMenu
            menu.addItem(ruleItem)
        }

        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(settings.islandHidden ? "显示顶部小岛" : "隐藏顶部小岛") { [weak self] in
            self?.settings.islandHidden.toggle()
        })
        menu.addItem(ClosureMenuItem("设置…", key: ",") { [weak self] in
            self?.openSettings()
        })
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem("退出喵岛", key: "q") {
            NSApp.terminate(nil)
        })
    }
}
