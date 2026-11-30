// battery — consumo total do notebook pela bateria. Uso: battery [amostras] (1 a cada 5 s)
import IOKit
import Foundation
let n = CommandLine.arguments.count > 1 ? Int(CommandLine.arguments[1]) ?? 12 : 12
let s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
func num(_ k: String) -> Int? { IORegistryEntryCreateCFProperty(s, k as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Int }
var ws: [Double] = []
for i in 0..<n {
    if i > 0 { Thread.sleep(forTimeInterval: 5) }
    guard let mV = num("Voltage"), let mA = num("InstantAmperage") ?? num("Amperage") else { continue }
    let a = Double(Int16(truncatingIfNeeded: mA)) / 1000
    ws.append(abs(a) * Double(mV) / 1000)
}
let sorted = ws.sorted()
print("amostras W:", ws.map { String(format: "%.1f", $0) }.joined(separator: " "))
if !sorted.isEmpty {
    let med = sorted[sorted.count / 2]
    let cap = Double(num("AppleRawMaxCapacity") ?? 0) / 1000 * Double(num("Voltage") ?? 0) / 1000
    print(String(format: "mediana %.1f W · bateria cheia ~%.0f Wh -> ~%.1f h", med, cap, med > 0 ? cap / med : 0))
}
