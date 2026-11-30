// gpuprobe — pede ao AcerTurbo.kext (1.3.0+) a leitura dos registradores de brilho (PWM) da GPU. So leitura.
import IOKit
import Foundation
let s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AcerTurbo"))
guard s != 0 else { print("AcerTurbo nao carregado"); exit(1) }
IORegistryEntrySetCFProperties(s, ["AcerGPUProbe": true] as CFDictionary)
guard let d = IORegistryEntryCreateCFProperty(s, "AcerGPUProbeData" as CFString, kCFAllocatorDefault, 0)?
        .takeRetainedValue() as? [String: String] else { print("sem dados (kext antigo?)"); exit(1) }
for k in d.keys.sorted() { print(k, d[k]!) }
for o in 0..<4 {
    if let dv = d["SOR\(o)_PWM_DIV"].flatMap({ UInt32($0.dropFirst(2), radix: 16) }),
       let ct = d["SOR\(o)_PWM_CTL"].flatMap({ UInt32($0.dropFirst(2), radix: 16) }),
       dv != 0, dv != 0xFFFFFFFF, dv & 0xFFF00000 != 0xBAD00000 {
        print(String(format: "SOR%d: brilho %.0f%% (%u de %u)", o, Double(ct & 0x7FFFFFFF) * 100 / Double(dv), ct & 0x7FFFFFFF, dv))
    }
}
