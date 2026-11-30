// BrightnessHUD.swift — quando o AcerTurbo.kext muda o brilho pelas teclas Fn, ele avisa os apps
// (kIOMessageServicePropertyChange). O AcerModes recebe o aviso, guarda o nivel e mostra o indicador
// de brilho do proprio macOS (OSDManager, framework privado; se nao existir, so nao mostra).

import AppKit
import IOKit

final class BrightnessWatcher {
    private var port: IONotificationPortRef?
    private var notifier: io_object_t = 0
    private let onChange: (Int) -> Void

    init(onChange: @escaping (Int) -> Void) { self.onChange = onChange }

    func start() {
        let s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AcerTurbo"))
        guard s != IO_OBJECT_NULL else { return }
        defer { IOObjectRelease(s) }
        port = IONotificationPortCreate(kIOMainPortDefault)
        guard let port = port else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), IONotificationPortGetRunLoopSource(port).takeUnretainedValue(), .defaultMode)
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOServiceAddInterestNotification(port, s, kIOGeneralInterest, { ctx, service, type, _ in
            guard let ctx = ctx, type == 0xE0000130 else { return }   // kIOMessageServicePropertyChange
            let me = Unmanaged<BrightnessWatcher>.fromOpaque(ctx).takeUnretainedValue()
            if let v = IORegistryEntryCreateCFProperty(service, "AcerBacklight" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? Int {
                DispatchQueue.main.async { me.onChange(v) }
            }
        }, ctx, &notifier)
    }
}

enum HUD {
    private static var manager: NSObject? = {
        dlopen("/System/Library/PrivateFrameworks/OSD.framework/OSD", RTLD_NOW)
        guard let cls = NSClassFromString("OSDManager") as? NSObject.Type else { return nil }
        let sel = NSSelectorFromString("sharedManager")
        guard cls.responds(to: sel) else { return nil }
        return cls.perform(sel)?.takeUnretainedValue() as? NSObject
    }()

    /// Mostra o indicador de brilho do macOS (16 quadradinhos).
    static func showBrightness(_ percent: Int) {
        guard let m = manager else { return }
        let sel = NSSelectorFromString("showImage:onDisplayID:priority:msecUntilFade:filledChiclets:totalChiclets:locked:")
        guard m.responds(to: sel) else { return }
        typealias Fn = @convention(c) (AnyObject, Selector, Int64, UInt32, UInt32, UInt32, UInt32, UInt32, Bool) -> Void
        let fn = unsafeBitCast(m.method(for: sel), to: Fn.self)
        let filled = UInt32((max(0, min(100, percent)) * 16 + 50) / 100)
        fn(m, sel, 1 /* brilho */, CGMainDisplayID(), 0x1F4, 1000, filled, 16, false)
    }
}
