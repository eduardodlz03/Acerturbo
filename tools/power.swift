// power — mede a energia da CPU (W) pelo AcerTurbo a cada 2 s. Uso: power [amostras]
import IOKit
import Foundation
let s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AcerTurbo"))
guard s != 0 else { print("AcerTurbo nao carregado"); exit(1) }
let n = CommandLine.arguments.count > 1 ? Int(CommandLine.arguments[1]) ?? 15 : 15
var ws: [Int] = []
IORegistryEntrySetCFProperties(s, ["AcerRefreshSensors": true] as CFDictionary)
for _ in 0..<n {
    Thread.sleep(forTimeInterval: 2)
    IORegistryEntrySetCFProperties(s, ["AcerRefreshSensors": true] as CFDictionary)
    let v = IORegistryEntryCreateCFProperty(s, "AcerSensors" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Int] ?? [:]
    if let w = v["CPUPackageW"] { ws.append(w) }
}
let sorted = ws.sorted()
print("amostras:", ws.map(String.init).joined(separator: " "))
if !sorted.isEmpty { print("min \(sorted.first!) W  mediana \(sorted[sorted.count/2]) W  max \(sorted.last!) W") }
