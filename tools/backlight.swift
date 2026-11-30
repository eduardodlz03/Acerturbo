// backlight — brilho da tela pelo AcerTurbo.kext (1.4.0+). Uso: backlight [5..100]  (sem argumento: so mostra)
import IOKit
import Foundation
let s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AcerTurbo"))
guard s != 0 else { print("AcerTurbo nao carregado"); exit(1) }
if CommandLine.arguments.count > 1, let v = Int(CommandLine.arguments[1]) {
    let r = IORegistryEntrySetCFProperties(s, ["AcerBacklight": NSNumber(value: v)] as CFDictionary)
    if r != KERN_SUCCESS { print(String(format: "erro 0x%08X", UInt32(bitPattern: r))); exit(1) }
}
let v = IORegistryEntryCreateCFProperty(s, "AcerBacklight" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Int
print("brilho:", v.map { "\($0)%" } ?? "desconhecido (use: backlight 100)")
