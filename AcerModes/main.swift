// AcerModes — app de barra de menus para o AcerTurbo.kext.
// Modos de desempenho, ventoinhas (Auto/Maximo), sensores e economia na bateria (Saver.swift).

import AppKit
import IOKit
import ServiceManagement

struct Profile {
    let value: Int
    let name: String
    let symbol: String
}

let profiles: [Profile] = [
    Profile(value: 0, name: "Silencioso", symbol: "leaf"),
    Profile(value: 1, name: "Balanceado", symbol: "gauge.with.dots.needle.33percent"),
    Profile(value: 4, name: "Desempenho", symbol: "gauge.with.dots.needle.67percent"),
    Profile(value: 5, name: "Turbo",      symbol: "bolt.fill"),
]

let fanAuto = 1, fanMax = 2

struct DriverState: Equatable {
    var profile: Int?
    var fan: Int?
    var enabled: Bool
}

enum Driver {
    static func service() -> io_service_t {
        IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AcerTurbo"))
    }

    static func prop(_ key: String, _ s: io_service_t) -> Any? {
        IORegistryEntryCreateCFProperty(s, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    /// nil se o kext nao estiver carregado.
    static func state() -> DriverState? {
        let s = service()
        guard s != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(s) }
        return DriverState(profile: prop("AcerProfile", s) as? Int,
                           fan: prop("AcerFanMode", s) as? Int,
                           enabled: prop("AcerActionsEnabled", s) as? Bool ?? false)
    }

    /// Pede ao kext para ler os sensores e devolve o resultado.
    static func sensors() -> [String: Int] {
        let s = service()
        guard s != IO_OBJECT_NULL else { return [:] }
        defer { IOObjectRelease(s) }
        _ = IORegistryEntrySetCFProperties(s, ["AcerRefreshSensors": true] as CFDictionary)
        return prop("AcerSensors", s) as? [String: Int] ?? [:]
    }

    static func set(_ key: String, _ value: Int) -> kern_return_t {
        let s = service()
        guard s != IO_OBJECT_NULL else { return KERN_FAILURE }
        defer { IOObjectRelease(s) }
        return IORegistryEntrySetCFProperties(s, [key: NSNumber(value: value)] as CFDictionary)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    private var timer: Timer?
    private var state: DriverState?
    private var loaded = true
    private var menuOpen = false
    private var cpuItem: NSMenuItem?
    private var gpuItem: NSMenuItem?
    private var sysItem: NSMenuItem?
    private var powerItem: NSMenuItem?
    private var limitItem: NSMenuItem?
    private let saver = PowerSaver()
    private var brightnessWatcher: BrightnessWatcher?
    private var saverKey = ""

    func applicationDidFinishLaunching(_ note: Notification) {
        menu.delegate = self
        item.menu = menu
        saver.onChange = { [weak self] in self?.saverChanged() }
        saver.start()
        Brightness.restore()
        brightnessWatcher = BrightnessWatcher { [weak self] v in
            Brightness.level = v          // tecla Fn mudou o brilho no kext
            HUD.showBrightness(v)
            if self?.menuOpen == true { self?.refresh(force: true) }
        }
        brightnessWatcher?.start()
        refresh(force: true)
        let t = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)   // continua rodando com o menu aberto
        timer = t
    }

    func applicationWillTerminate(_ note: Notification) {
        saver.shutdown()
    }

    private func saverChanged() {
        let t = saver.target(for: saver.situation)
        let key = "\(saver.enabled)|\(saver.situation)|\(t.cap)|\(HPM.available)"
        if key == saverKey { return }
        saverKey = key
        refresh(force: true)
    }

    private func tick() {
        saver.evaluate()   // garante o estado mesmo se uma notificacao se perder
        refresh(force: false)
        if menuOpen { updateSensors() }
    }

    private func refresh(force: Bool) {
        let st = Driver.state()
        let nowLoaded = st != nil
        if !force && nowLoaded == loaded && st == state { return }
        loaded = nowLoaded
        state = st
        updateIcon()
        rebuildMenu()
    }

    private func updateIcon() {
        guard let button = item.button else { return }
        let p = profiles.first { $0.value == state?.profile }
        let symbol = loaded ? (p?.symbol ?? "questionmark.circle") : "exclamationmark.triangle"
        let img = NSImage(systemSymbolName: symbol, accessibilityDescription: p?.name ?? "AcerModes")
        img?.isTemplate = true
        button.image = img
        let fan = state?.fan == fanMax ? "Máximo" : "Automático"
        button.toolTip = loaded ? "Modo: \(p?.name ?? "desconhecido") · Ventoinhas: \(fan)"
                                : "AcerTurbo.kext não carregado"
    }

    func menuWillOpen(_ menu: NSMenu) {
        menuOpen = true
        refresh(force: true)
        updateSensors()
    }

    func menuDidClose(_ menu: NSMenu) {
        menuOpen = false
    }

    private func rebuildMenu() {
        menu.removeAllItems()
        let enabled = loaded && (state?.enabled ?? false)

        if !loaded {
            menu.addItem(disabled("AcerTurbo.kext não está carregado"))
        } else if !enabled {
            menu.addItem(disabled("Modo somente-log: falta -acerturbo nos boot-args"))
        }

        menu.addItem(header("Modo"))
        for p in profiles {
            let mi = NSMenuItem(title: p.name, action: #selector(chooseProfile(_:)), keyEquivalent: "")
            mi.target = self
            mi.tag = p.value
            mi.image = NSImage(systemSymbolName: p.symbol, accessibilityDescription: p.name)
            mi.state = (p.value == state?.profile) ? .on : .off
            mi.isEnabled = enabled
            menu.addItem(mi)
        }

        menu.addItem(.separator())
        menu.addItem(header("Ventoinhas"))
        for (value, title, symbol) in [(fanAuto, "Automático", "fan"), (fanMax, "Máximo", "fan.fill")] {
            let mi = NSMenuItem(title: title, action: #selector(chooseFan(_:)), keyEquivalent: "")
            mi.target = self
            mi.tag = value
            mi.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
            mi.state = (value == state?.fan) ? .on : .off
            mi.isEnabled = enabled
            menu.addItem(mi)
        }

        if loaded {
            menu.addItem(.separator())
            menu.addItem(header("Sensores"))
            cpuItem = disabled("CPU  —"); gpuItem = disabled("GPU  —"); sysItem = disabled("Sistema  —")
            powerItem = disabled("Energia CPU  —"); limitItem = disabled("Limites CPU  —")
            for mi in [cpuItem!, gpuItem!, sysItem!, powerItem!, limitItem!] { menu.addItem(mi) }
            if menuOpen { updateSensors() }
        } else {
            cpuItem = nil; gpuItem = nil; sysItem = nil; powerItem = nil; limitItem = nil
        }

        if loaded {
            menu.addItem(.separator())
            menu.addItem(header("Brilho da tela"))
            menu.addItem(brightnessItem())
        }

        menu.addItem(.separator())
        menu.addItem(header("Economia de energia"))
        let sv = NSMenuItem(title: "Economizar automaticamente na bateria", action: #selector(toggleSaver(_:)), keyEquivalent: "")
        sv.target = self
        sv.image = NSImage(systemSymbolName: "battery.75percent", accessibilityDescription: nil)
        sv.state = saver.enabled ? .on : .off
        sv.toolTip = "Ligado: ao tirar da tomada aplica teto de CPU, perfil Silencioso e 60 Hz; na tomada volta ao desempenho total. Desligado: o app não muda nada sozinho."
        menu.addItem(sv)
        let t = saver.target(for: saver.situation)
        let hz = Display.refresh().map { "\(Int($0.rounded())) Hz" } ?? "—"
        let status: String
        if !saver.enabled {
            status = "Desligado: nada muda sozinho"
        } else if saver.situation == .ac {
            status = "Na tomada: desempenho total · \(hz)"
        } else {
            status = "\(saver.situation.label): economizando · CPU até \(PowerSaver.ghz(t.cap)) · \(hz)"
        }
        menu.addItem(disabled(status))
        if !HPM.available {
            menu.addItem(disabled("HybridPM 1.1 não carregado: sem teto de CPU"))
        }
        if let b = Battery.read(), b.onBattery {
            var line = String(format: "Consumo total: %.1f W", b.watts).replacingOccurrences(of: ".", with: ",")
            if let m = b.minutesLeft { line += " · ~\(m / 60)h\(String(format: "%02d", m % 60)) restantes" }
            if let p = b.percent { line += " · \(p)%" }
            menu.addItem(disabled(line))
        }
        menu.addItem(capMenu("Teto na bateria", \.capBattery))
        menu.addItem(capMenu("Teto na bateria + Pouca Energia", \.capBatteryLow))
        menu.addItem(brightnessBatteryMenu())

        menu.addItem(.separator())
        let login = NSMenuItem(title: "Abrir ao iniciar sessão", action: #selector(toggleLogin(_:)), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        menu.addItem(NSMenuItem(title: "Sair", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    private func updateSensors() {
        guard loaded, cpuItem != nil else { return }
        let s = Driver.sensors()
        func temp(_ k: String) -> String { s[k].map { "\($0) °C" } ?? "—" }
        func rpm(_ k: String) -> String { s[k].map { "\($0) RPM" } ?? "—" }
        cpuItem?.title = "CPU  \(temp("CPUTemp"))  ·  \(rpm("CPUFanRPM"))"
        gpuItem?.title = "GPU  \(temp("GPUTemp"))  ·  \(rpm("GPUFanRPM"))"
        sysItem?.title = "Sistema  \(temp("SystemTemp"))"
        powerItem?.title = "Energia CPU  \(s["CPUPackageW"].map { "\($0) W" } ?? "—")"
        if let pl1 = s["PL1W"], let pl2 = s["PL2W"] {
            limitItem?.title = "Limites CPU  PL1 \(pl1) W · PL2 \(pl2) W" + (s["PLLocked"] == 1 ? "  (travado)" : "")
        }
    }

    private func brightnessItem() -> NSMenuItem {
        let mi = NSMenuItem()
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 240, height: 28))
        let slider = NSSlider(value: Double(Brightness.level), minValue: Double(Brightness.minimum), maxValue: 100,
                              target: self, action: #selector(brightnessChanged(_:)))
        slider.frame = NSRect(x: 40, y: 4, width: 150, height: 20)
        slider.isContinuous = true
        let sun = NSImageView(frame: NSRect(x: 16, y: 6, width: 16, height: 16))
        sun.image = NSImage(systemSymbolName: "sun.max", accessibilityDescription: "Brilho")
        let label = NSTextField(labelWithString: "\(Brightness.level)%")
        label.frame = NSRect(x: 196, y: 6, width: 40, height: 16)
        label.font = .menuFont(ofSize: 12)
        label.tag = 77
        view.addSubview(sun); view.addSubview(slider); view.addSubview(label)
        mi.view = view
        return mi
    }

    @objc private func brightnessChanged(_ sender: NSSlider) {
        let v = Int(sender.doubleValue.rounded())
        Brightness.set(v)
        (sender.superview?.viewWithTag(77) as? NSTextField)?.stringValue = "\(v)%"
    }

    private func brightnessBatteryMenu() -> NSMenuItem {
        let current = saver.brightnessBattery
        let name = current == 0 ? "não mudar" : "\(current)%"
        let parent = NSMenuItem(title: "Brilho na bateria: \(name)", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for v in [0, 20, 30, 40, 50, 60, 70] {
            let mi = NSMenuItem(title: v == 0 ? "não mudar" : "\(v)%", action: #selector(chooseBatteryBrightness(_:)), keyEquivalent: "")
            mi.target = self
            mi.tag = v
            mi.state = v == current ? .on : .off
            sub.addItem(mi)
        }
        parent.submenu = sub
        parent.isEnabled = saver.enabled
        return parent
    }

    @objc private func chooseBatteryBrightness(_ sender: NSMenuItem) {
        saver.brightnessBattery = sender.tag
        refresh(force: true)
    }

    private func capMenu(_ title: String, _ key: ReferenceWritableKeyPath<PowerSaver, Int>) -> NSMenuItem {
        let current = saver[keyPath: key]
        let parent = NSMenuItem(title: "\(title): \(PowerSaver.ghz(current))", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for c in PowerSaver.capChoices {
            let mi = NSMenuItem(title: PowerSaver.ghz(c), action: #selector(chooseCap(_:)), keyEquivalent: "")
            mi.target = self
            mi.state = c == current ? .on : .off
            mi.representedObject = CapChoice(key: key, value: c)
            sub.addItem(mi)
        }
        parent.submenu = sub
        parent.isEnabled = saver.enabled
        return parent
    }

    @objc private func chooseCap(_ sender: NSMenuItem) {
        guard let c = sender.representedObject as? CapChoice else { return }
        saver[keyPath: c.key] = c.value
        refresh(force: true)
    }

    @objc private func toggleSaver(_ sender: NSMenuItem) {
        saver.enabled.toggle()
        refresh(force: true)
    }

    private func header(_ title: String) -> NSMenuItem {
        if #available(macOS 14.0, *) { return NSMenuItem.sectionHeader(title: title) }
        return disabled(title)
    }

    private func disabled(_ title: String) -> NSMenuItem {
        let mi = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        mi.isEnabled = false
        return mi
    }

    private func report(_ r: kern_return_t, _ what: String) {
        guard r != KERN_SUCCESS else { return }
        let a = NSAlert()
        a.messageText = "Não foi possível mudar \(what)"
        a.informativeText = String(format: "Erro 0x%08X. Veja: sudo dmesg | grep AcerTurbo", UInt32(bitPattern: r))
        a.runModal()
    }

    @objc private func chooseProfile(_ sender: NSMenuItem) {
        report(Driver.set("AcerProfile", sender.tag), "o modo")
        refresh(force: true)
    }

    @objc private func chooseFan(_ sender: NSMenuItem) {
        report(Driver.set("AcerFanMode", sender.tag), "as ventoinhas")
        refresh(force: true)
    }

    @objc private func toggleLogin(_ sender: NSMenuItem) {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            let a = NSAlert()
            a.messageText = "Não foi possível alterar o início automático"
            a.informativeText = "\(error.localizedDescription)\n\nAlternativa: Ajustes do Sistema > Geral > Itens de Início > + > AcerModes."
            a.runModal()
        }
        rebuildMenu()
    }
}

/// Brilho da tela pelo AcerTurbo.kext (PWM da GPU). Lembra o ultimo nivel e reaplica ao abrir o app.
enum Brightness {
    static let minimum = 5
    static var level: Int {
        get { (UserDefaults.standard.object(forKey: "brightness") as? Int) ?? 100 }
        set { UserDefaults.standard.set(newValue, forKey: "brightness") }
    }
    static func set(_ v: Int) {
        let c = max(minimum, min(100, v))
        level = c
        _ = Driver.set("AcerBacklight", c)
    }
    static func restore() { _ = Driver.set("AcerBacklight", level) }
}

final class CapChoice: NSObject {
    let key: ReferenceWritableKeyPath<PowerSaver, Int>
    let value: Int
    init(key: ReferenceWritableKeyPath<PowerSaver, Int>, value: Int) { self.key = key; self.value = value }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
