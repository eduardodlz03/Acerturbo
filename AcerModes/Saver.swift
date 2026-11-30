// Saver.swift — "Economia na bateria" do AcerModes.
//
// Situacao             Teto CPU (HybridPM)       EPP   Perfil Acer   Tela
// Tomada               sem teto                  64    (o seu)       240 Hz (a maior)
// Bateria              capBattery    (2.0 GHz)   128   Silencioso    60 Hz
// Bateria + Pouca En.  capBatteryLow (1.6 GHz)   192   Silencioso    60 Hz
//
// Perfil e tela mudam quando a situacao muda (e quando o app abre); depois disso uma troca manual e
// respeitada ate a proxima mudanca. Na volta para a tomada o perfil volta ao de antes da bateria.
// O teto e o EPP vao para os sysctls debug.hybridpm.cap / .epp do HybridPM 1.1+ (gravaveis sem senha).

import AppKit
import CoreGraphics
import IOKit.ps

enum HPM {
    static let defaultEPP: Int32 = 64   // padrao do HybridPM

    static func get(_ name: String) -> Int32? {
        var v: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname(name, &v, &size, nil, 0) == 0 ? v : nil
    }

    @discardableResult
    static func set(_ name: String, _ value: Int32) -> Bool {
        if get(name) == value { return true }
        var v = value
        return sysctlbyname(name, nil, nil, &v, MemoryLayout<Int32>.size) == 0
    }

    /// HybridPM 1.1+ carregado (tem o sysctl do teto).
    static var available: Bool { HPM.get("debug.hybridpm.cap") != nil }
}

enum Display {
    static func builtin() -> CGDirectDisplayID? {
        var n: UInt32 = 0
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        guard CGGetOnlineDisplayList(16, &ids, &n) == .success else { return nil }
        return ids.prefix(Int(n)).first { CGDisplayIsBuiltin($0) != 0 }
    }

    static func refresh() -> Double? {
        guard let id = builtin(), let m = CGDisplayCopyDisplayMode(id) else { return nil }
        return m.refreshRate
    }

    /// Troca so a taxa de atualizacao, mantendo a resolucao atual. hz = 0 escolhe a maior.
    @discardableResult
    static func setRefresh(_ hz: Double) -> Bool {
        guard let id = builtin(), let cur = CGDisplayCopyDisplayMode(id) else { return false }
        if abs(cur.refreshRate - hz) < 0.5 { return true }
        let opts = [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary
        guard let modes = CGDisplayCopyAllDisplayModes(id, opts) as? [CGDisplayMode] else { return false }
        let same = modes.filter {
            $0.width == cur.width && $0.height == cur.height &&
            $0.pixelWidth == cur.pixelWidth && $0.pixelHeight == cur.pixelHeight && $0.isUsableForDesktopGUI()
        }
        let pick = hz > 0 ? same.min(by: { abs($0.refreshRate - hz) < abs($1.refreshRate - hz) })
                          : same.max(by: { $0.refreshRate < $1.refreshRate })
        guard let target = pick,
              abs(target.refreshRate - cur.refreshRate) >= 0.5 else { return false }
        var cfg: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&cfg) == .success else { return false }
        CGConfigureDisplayWithDisplayMode(cfg, id, target, nil)
        return CGCompleteDisplayConfiguration(cfg, .forSession) == .success
    }
}

final class PowerSaver {
    static let capChoices: [Int] = [0, 12, 14, 15, 16, 18, 20, 22, 25, 30]

    enum Situation: Equatable {
        case ac, battery, batteryLow
        var label: String {
            switch self {
            case .ac:         return "Tomada"
            case .battery:    return "Bateria"
            case .batteryLow: return "Bateria + Pouca Energia"
            }
        }
    }

    private let d = UserDefaults.standard
    var onChange: (() -> Void)?

    init() {
        d.register(defaults: ["saverEnabled": true, "capBattery": 20, "capBatteryLow": 16, "brightnessBattery": 40])
    }

    var enabled: Bool {
        get { d.bool(forKey: "saverEnabled") }
        set { d.set(newValue, forKey: "saverEnabled"); evaluate() }
    }
    var capBattery: Int    { get { d.integer(forKey: "capBattery") }    set { d.set(newValue, forKey: "capBattery"); evaluate() } }
    var capBatteryLow: Int { get { d.integer(forKey: "capBatteryLow") } set { d.set(newValue, forKey: "capBatteryLow"); evaluate() } }
    /// Brilho ao tirar da tomada (0 = nao mudar). So abaixa: se o brilho ja estiver menor, fica como esta.
    var brightnessBattery: Int {
        get { d.integer(forKey: "brightnessBattery") }
        set {
            d.set(newValue, forKey: "brightnessBattery")
            if batteryApplied, newValue > 0 { Brightness.set(newValue) }   // ja na bateria: aplica na hora
        }
    }

    // Estado da passagem para a bateria (guardado para sobreviver a um reinicio do app).
    private var batteryApplied: Bool { get { d.bool(forKey: "batteryApplied") } set { d.set(newValue, forKey: "batteryApplied") } }
    private var savedProfile: Int?   { get { d.object(forKey: "savedProfile") as? Int } set { d.set(newValue, forKey: "savedProfile") } }
    private var savedBrightness: Int? { get { d.object(forKey: "savedBrightness") as? Int } set { d.set(newValue, forKey: "savedBrightness") } }

    private(set) var situation: Situation = .ac
    private var lastApplied: Situation?
    private var psSource: CFRunLoopSource?

    static func onBattery() -> Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else { return false }
        return (type as String) == kIOPSBatteryPowerValue
    }

    func start() {
        let ctx = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())
        if let src = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx = ctx else { return }
            Unmanaged<PowerSaver>.fromOpaque(ctx).takeUnretainedValue().evaluate()
        }, ctx)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), src, .defaultMode)
            psSource = src
        }
        NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            self?.evaluate()
        }
        evaluate()
    }

    /// Teto atual (100 MHz) e EPP para a situacao.
    func target(for s: Situation) -> (cap: Int, epp: Int32) {
        guard enabled else { return (0, HPM.defaultEPP) }
        switch s {
        case .ac:         return (0, HPM.defaultEPP)
        case .battery:    return (capBattery, 128)
        case .batteryLow: return (capBatteryLow, 192)
        }
    }

    func evaluate() {
        if !Thread.isMainThread { DispatchQueue.main.async { self.evaluate() }; return }
        let bat = PowerSaver.onBattery()
        let low = ProcessInfo.processInfo.isLowPowerModeEnabled
        situation = bat ? (low ? .batteryLow : .battery) : .ac

        if enabled && bat && !batteryApplied { enterBattery() }
        if batteryApplied && (!bat || !enabled) { leaveBattery() }

        // Tela: 60 Hz na bateria, a maior (240 Hz) na tomada. So quando a situacao muda,
        // para nao brigar com uma troca manual.
        if enabled && situation != lastApplied {
            Display.setRefresh(bat ? 60 : 0)
        }
        lastApplied = enabled ? situation : nil

        let t = target(for: situation)
        if HPM.available {
            HPM.set("debug.hybridpm.cap", Int32(t.cap))
            HPM.set("debug.hybridpm.epp", t.epp)
        }
        onChange?()
    }

    private func enterBattery() {
        let profile = Driver.state()?.profile
        savedProfile = profile
        if let p = profile, p != 0 { _ = Driver.set("AcerProfile", 0) }   // Silencioso
        let b = Brightness.level
        savedBrightness = b
        if brightnessBattery > 0, b > brightnessBattery { Brightness.set(brightnessBattery) }
        batteryApplied = true
    }

    private func leaveBattery() {
        // So volta o perfil se ainda estiver no Silencioso que nos colocamos.
        if let p = savedProfile, p != 0, Driver.state()?.profile == 0 { _ = Driver.set("AcerProfile", p) }
        savedProfile = nil
        // Brilho: volta ao nivel de antes da bateria.
        if let b = savedBrightness { Brightness.set(b) }
        savedBrightness = nil
        batteryApplied = false
    }

    /// Ao sair do app: tira o teto (o perfil e a tela ficam como estao).
    func shutdown() {
        if HPM.available {
            HPM.set("debug.hybridpm.cap", 0)
            HPM.set("debug.hybridpm.epp", HPM.defaultEPP)
        }
    }

    static func ghz(_ cap: Int) -> String {
        cap == 0 ? "sem teto" : String(format: "%.1f GHz", Double(cap) / 10).replacingOccurrences(of: ".", with: ",")
    }
}

/// Consumo total do notebook lido da bateria (so faz sentido descarregando).
enum Battery {
    struct Reading { let watts: Double; let minutesLeft: Int?; let percent: Int?; let onBattery: Bool }

    static func read() -> Reading? {
        let s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard s != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(s) }
        func num(_ k: String) -> Int? {
            IORegistryEntryCreateCFProperty(s, k as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Int
        }
        guard let mV = num("Voltage"), let mA = num("InstantAmperage") ?? num("Amperage") else { return nil }
        let amps = Double(Int16(truncatingIfNeeded: mA)) / 1000   // negativo = descarregando
        let watts = abs(amps) * Double(mV) / 1000
        let onBat = !(IORegistryEntryCreateCFProperty(s, "ExternalConnected" as CFString, kCFAllocatorDefault, 0)?
                        .takeRetainedValue() as? Bool ?? true)
        var left: Int?
        if onBat, amps < -0.05, let cap = num("AppleRawCurrentCapacity") {
            left = Int(Double(cap) / 1000 / abs(amps) * 60)
        }
        var pct: Int?
        if let cur = num("AppleRawCurrentCapacity"), let max = num("AppleRawMaxCapacity"), max > 0 { pct = cur * 100 / max }
        return Reading(watts: watts, minutesLeft: left, percent: pct, onBattery: onBat)
    }
}
