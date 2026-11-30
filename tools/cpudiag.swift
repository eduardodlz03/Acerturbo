// cpudiag — pede ao AcerTurbo.kext (v1.2.1+) para ler os MSRs de frequencia em todos os nucleos.
// Uso: cpudiag [1|todos]   (1 = so uma thread em carga; todos = uma por nucleo logico)
import IOKit
import Foundation

let s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AcerTurbo"))
guard s != 0 else { print("AcerTurbo nao carregado"); exit(1) }

let mode = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "todos"
let n = mode == "1" ? 1 : ProcessInfo.processInfo.activeProcessorCount
let end = Date().addingTimeInterval(6)
let group = DispatchGroup()

for _ in 0..<n {
    group.enter()
    Thread {
        var x = 0.0
        while Date() < end {
            for i in 0..<200_000 { x += Double(i).squareRoot() }   // carga
            IORegistryEntrySetCFProperties(s, ["AcerCPUDiag": true] as CFDictionary)
        }
        if x < 0 { print(x) }
        group.leave()
    }.start()
}
group.wait()

guard let d = IORegistryEntryCreateCFProperty(s, "AcerCPUDiagData" as CFString, kCFAllocatorDefault, 0)?
        .takeRetainedValue() as? [String: Any] else { print("sem dados (kext antigo?)"); exit(1) }
print("Ratio base (x100 MHz):", d["BaseRatio"] ?? "?")
print("Turbo ratio limit (1..8 nucleos):", d["TurboRatioLimit"] ?? "?")
if let cpus = d["CPUs"] as? [String: String] {
    for k in cpus.keys.sorted() { print(k, cpus[k]!) }
}
