//
//  AcerTurbo.cpp  (v1.2)
//  Botao TURBO e modos de desempenho do Acer Predator PT316-51s no macOS.
//
//  - Prende-se ao dispositivo WMI da Acer (\_SB.PC00.WMID, _HID PNP0C14, _UID "APGe"),
//    que tem os metodos WMBH (interface gaming) e _WED (eventos).
//  - Notify(WMID, 0xBC) -> _WED(0xBC). Evento 07 04 = tecla TURBO.
//  - Perfil: WMBH(0, 0x16, {0x0B, perfil}) define; WMBH(0, 0x17, {0x0B}) le (resposta 00 <perfil>).
//    Perfis: 0x00 Silencioso, 0x01 Balanceado, 0x04 Desempenho, 0x05 Turbo.
//  - So muda algo com o boot-arg -acerturbo. Sem ele, so registra no log.
//  - acerturbo_profile=N aplica um perfil no boot.
//  - Tecla TURBO alterna Turbo <-> ultimo modo nao-Turbo.
//  - Ventoinhas (v1.2): WMBH(0, 0x0E, u64) = SET_GAMING_FAN_BEHAVIOR (igual ao acer-wmi do Linux).
//    1 = Automatico, 2 = Maximo. Entrar no Turbo liga o Maximo; sair do Turbo volta ao Automatico
//    (desligue isso com o boot-arg -acerturbonofan).
//  - Sensores (v1.2): WMBH(0, 0x05, {0x01, id}) le do EC: 1 temp CPU, 2 RPM CPU, 3 temp sistema,
//    6 RPM GPU, 0x0A temp GPU. So leitura; funciona mesmo sem -acerturbo.
//  - Energia da CPU (v1.2, so leitura): MSR 0x606/0x610/0x611 -> PL1, PL2, trava e watts do pacote.
//  - Publica no ioreg: AcerProfile, AcerProfileName, AcerFanMode, AcerActionsEnabled, AcerSensors.
//  - Apps (IORegistryEntrySetCFProperties):
//      {"AcerProfile": n}          muda o perfil (0, 1, 4, 5)
//      {"AcerFanMode": n}          muda as ventoinhas (1 Auto, 2 Maximo)
//      {"AcerRefreshSensors": true} atualiza AcerSensors
//
//  Logs:   sudo dmesg | grep AcerTurbo
//  Estado: ioreg -l -c AcerTurbo | grep Acer
//

#include <IOKit/IOService.h>
#include <IOKit/IOLib.h>
#include <IOKit/IOLocks.h>
#include <IOKit/acpi/IOACPIPlatformDevice.h>
#include <IOKit/pci/IOPCIDevice.h>
#include <i386/proc_reg.h>
#include <kern/clock.h>
#include <libkern/c++/OSData.h>
#include <libkern/c++/OSNumber.h>
#include <libkern/c++/OSString.h>
#include <libkern/c++/OSBoolean.h>
#include <libkern/c++/OSDictionary.h>
#include <pexpert/pexpert.h>
#include <libkern/libkern.h>
#include <string.h>

#ifndef kIOACPIMessageDeviceNotification
#define kIOACPIMessageDeviceNotification iokit_family_msg(sub_iokit_acpi, 0x10)
#endif

#define LOG(fmt, ...) IOLog("AcerTurbo: " fmt "\n", ##__VA_ARGS__)

static const UInt32 kAcerEventNotify      = 0xBC;
static const UInt32 kWMBHSetMisc          = 0x16;
static const UInt32 kWMBHGetMisc          = 0x17;
static const UInt8  kMiscPlatformProfile  = 0x0B;
static const UInt8  kProfileQuiet         = 0x00;
static const UInt8  kProfileBalanced      = 0x01;
static const UInt8  kProfilePerformance   = 0x04;
static const UInt8  kProfileTurbo         = 0x05;
static const UInt8  kProfileUnknown       = 0xFF;
static const UInt32 kWMBHGetSysInfo       = 0x05;  // GET_GAMING_SYS_INFO
static const UInt32 kWMBHSetFan           = 0x0E;  // SET_GAMING_FAN_BEHAVIOR
static const UInt8  kFanUnknown           = 0;
static const UInt8  kFanAuto              = 1;
static const UInt8  kFanMax               = 2;
static const UInt8  kEventGamingKey       = 0x07;
static const UInt8  kKeyTurbo             = 0x04;

static const char *kPropProfile     = "AcerProfile";
static const char *kPropProfileName = "AcerProfileName";
static const char *kPropActions     = "AcerActionsEnabled";
static const char *kPropFan         = "AcerFanMode";
static const char *kPropSensors     = "AcerSensors";
static const char *kPropRefresh     = "AcerRefreshSensors";
static const char *kPropDiagReq     = "AcerCPUDiag";      // pedido (setProperties)
static const char *kPropGPUReq      = "AcerGPUProbe";     // pedido: ler registradores de brilho da GPU
static const char *kPropGPUOut      = "AcerGPUProbeData"; // resultado no ioreg
static const char *kPropBacklight   = "AcerBacklight";    // brilho da tela em % (ler / escrever)
static const UInt32 kBacklightMin   = 5;                  // nunca apagar a tela por completo
static const char *kPropDiagOut     = "AcerCPUDiagData";  // resultado no ioreg

// Diagnostico de frequencia (so leitura). MSRs que existem no Alder Lake:
// 0xCE PLATFORM_INFO, 0x1AD TURBO_RATIO_LIMIT, 0x198 PERF_STATUS, 0x199 PERF_CTL,
// 0x770 PM_ENABLE, 0x771 HWP_CAPABILITIES, 0x774 HWP_REQUEST (os 0x77x so se CPUID diz HWP).
static inline void cpuidq(UInt32 leaf, UInt32 sub, UInt32 r[4]) {
    __asm__ volatile("cpuid" : "=a"(r[0]), "=b"(r[1]), "=c"(r[2]), "=d"(r[3]) : "a"(leaf), "c"(sub));
}

struct SensorDef { UInt8 id; const char *key; };
static const SensorDef kSensors[] = {
    { 0x01, "CPUTemp" },
    { 0x02, "CPUFanRPM" },
    { 0x03, "SystemTemp" },
    { 0x06, "GPUFanRPM" },
    { 0x0A, "GPUTemp" },
};

static bool validProfile(UInt32 p) {
    return p == kProfileQuiet || p == kProfileBalanced || p == kProfilePerformance || p == kProfileTurbo;
}

static const char *profileName(UInt8 p) {
    switch (p) {
        case kProfileQuiet:       return "Silencioso";
        case kProfileBalanced:    return "Balanceado";
        case kProfilePerformance: return "Desempenho";
        case kProfileTurbo:       return "Turbo";
        default:                  return "Desconhecido";
    }
}

class AcerTurbo : public IOService {
    OSDeclareDefaultStructors(AcerTurbo)

    IOACPIPlatformDevice *wmi {nullptr};
    IOLock *lock {nullptr};
    bool  actionsEnabled {false};
    bool  fanFollowsTurbo {true};
    UInt8 fanMode {kFanUnknown};
    UInt32 lastEnergy {0};
    UInt64 lastEnergyNs {0};
    UInt8 current {kProfileUnknown};
    UInt8 lastNonTurbo {kProfileBalanced};

    IOReturn callWMBH(UInt32 method, const UInt8 in[8], UInt8 out[16], UInt32 *outLen);
    void     logBytes(const char *what, const UInt8 *b, UInt32 len);
    IOReturn applyProfileLocked(UInt8 profile);
    IOReturn applyFanLocked(UInt8 mode);
    IOReturn changeModeLocked(UInt8 profile);
    void     readSensorsLocked();
    void     readPowerLocked(OSDictionary *dict);
    void     cpuDiagLocked();
    void     gpuProbeLocked();
    IOReturn backlightLocked(SInt32 setPct, UInt32 *outPct);
    // Teclas Fn de brilho: a BIOS faz Notify(LCD0, 0x86 aumentar / 0x87 diminuir). Escutamos o LCD0.
    IOService  *lcd0 {nullptr};
    IOACPIPlatformDevice *awmi {nullptr};
    UInt32      backlightPct {0};
    IOACPIPlatformDevice *findAWMI();
    IOReturn    wmaa(UInt8 mode, UInt32 level, UInt32 *ret);
    IONotifier *lcd0Notifier {nullptr};
    void        attachLCD0();
    static IOReturn lcd0Message(void *target, void *ref, UInt32 type, IOService *prov, void *arg, vm_size_t size);
    void        brightnessKey(bool up);
    // Leituras por nucleo guardadas aqui (memoria do kext). NUNCA guardar uma colecao
    // ja publicada no IORegistry: ela fica imutavel e altera-la causa kernel panic.
    struct DiagEntry { UInt32 apic; char line[200]; };
    DiagEntry diag[32] {};
    UInt32    diagCount {0};
    UInt8    readProfileLocked();
    void     publishLocked();
    void     handleEvent();

public:
    IOService *probe(IOService *provider, SInt32 *score) override;
    bool       start(IOService *provider) override;
    void       stop(IOService *provider) override;
    void       free() override;
    IOReturn   message(UInt32 type, IOService *provider, void *argument) override;
    IOReturn   setProperties(OSObject *properties) override;
};

OSDefineMetaClassAndStructors(AcerTurbo, IOService)

void AcerTurbo::logBytes(const char *what, const UInt8 *b, UInt32 len) {
    char line[3 * 32 + 1] = {0};
    UInt32 n = len > 32 ? 32 : len;
    for (UInt32 i = 0; i < n; i++)
        snprintf(line + i * 3, sizeof(line) - i * 3, "%02X ", b[i]);
    LOG("%s (%u bytes): %s", what, len, line);
}

IOReturn AcerTurbo::callWMBH(UInt32 method, const UInt8 in[8], UInt8 out[16], UInt32 *outLen) {
    OSNumber *inst = OSNumber::withNumber(0ULL, 32);
    OSNumber *mid  = OSNumber::withNumber((unsigned long long)method, 32);
    OSData   *buf  = OSData::withBytes(in, 8);
    OSObject *params[3] = { inst, mid, buf };
    OSObject *ret = nullptr;

    IOReturn r = kIOReturnNoMemory;
    if (inst && mid && buf)
        r = wmi->evaluateObject("WMBH", &ret, params, 3);

    if (outLen) *outLen = 0;
    if (r == kIOReturnSuccess && ret) {
        if (OSData *d = OSDynamicCast(OSData, ret)) {
            UInt32 len = d->getLength();
            if (len > 16) len = 16;
            if (out) memcpy(out, d->getBytesNoCopy(), len);
            if (outLen) *outLen = len;
        } else if (OSNumber *n = OSDynamicCast(OSNumber, ret)) {
            LOG("WMBH 0x%X devolveu numero 0x%llX", method, n->unsigned64BitValue());
        }
    }
    OSSafeReleaseNULL(ret);
    OSSafeReleaseNULL(inst);
    OSSafeReleaseNULL(mid);
    OSSafeReleaseNULL(buf);
    return r;
}

// Le o perfil da BIOS e atualiza 'current'. Devolve o perfil ou kProfileUnknown.
UInt8 AcerTurbo::readProfileLocked() {
    UInt8 in[8] = { kMiscPlatformProfile, 0, 0, 0, 0, 0, 0, 0 };
    UInt8 out[16] = {0};
    UInt32 len = 0;
    IOReturn r = callWMBH(kWMBHGetMisc, in, out, &len);
    if (r != kIOReturnSuccess || len < 2 || out[0] != 0) {
        LOG("ler perfil falhou (0x%X, %u bytes)", r, len);
        if (len) logBytes("resposta (WMBH 0x17)", out, len);
        return kProfileUnknown;
    }
    current = out[1];
    if (validProfile(current) && current != kProfileTurbo) lastNonTurbo = current;
    publishLocked();
    return current;
}

IOReturn AcerTurbo::applyProfileLocked(UInt8 profile) {
    UInt8 in[8] = { kMiscPlatformProfile, profile, 0, 0, 0, 0, 0, 0 };
    UInt8 out[16] = {0};
    UInt32 len = 0;
    IOReturn r = callWMBH(kWMBHSetMisc, in, out, &len);
    LOG("definir perfil 0x%02X (%s) -> resultado 0x%X", profile, profileName(profile), r);
    if (len) logBytes("resposta (WMBH 0x16)", out, len);

    UInt8 now = readProfileLocked();
    if (r == kIOReturnSuccess && now != profile) {
        LOG("aviso: pedi 0x%02X mas a BIOS informa 0x%02X", profile, now);
        r = kIOReturnError;
    }
    LOG("modo atual: %s", profileName(current));
    return r;
}

// Mesmo calculo do WMID_gaming_set_fan_mode() do Linux, com 1 ventoinha de CPU e 1 de GPU:
// Auto = 0x0055000F, Maximo = 0x00AA000F.
IOReturn AcerTurbo::applyFanLocked(UInt8 mode) {
    const int cpuFans = 1, gpuFans = 1;
    UInt64 cfg1 = 0, cfg2 = 0;
    if (cpuFans > 0) cfg2 |= 1;
    for (int i = 0; i < cpuFans + gpuFans; i++) cfg2 |= 1ULL << (i + 1);
    for (int i = 0; i < gpuFans; i++)           cfg2 |= 1ULL << (i + 3);
    if (cpuFans > 0) cfg1 |= mode;
    for (int i = 0; i < cpuFans + gpuFans; i++) cfg1 |= (UInt64)mode << (2 * i + 2);
    for (int i = 0; i < gpuFans; i++)           cfg1 |= (UInt64)mode << (2 * i + 6);
    UInt64 v = cfg2 | (cfg1 << 16);

    UInt8 in[8];
    for (int i = 0; i < 8; i++) in[i] = (UInt8)(v >> (8 * i));
    UInt8 out[16] = {0};
    UInt32 len = 0;
    IOReturn r = callWMBH(kWMBHSetFan, in, out, &len);
    LOG("ventoinhas -> %s (0x%08llX) resultado 0x%X", mode == kFanMax ? "MAXIMO" : "Automatico", v, r);
    if (len) logBytes("resposta (WMBH 0x0E)", out, len);
    if (r == kIOReturnSuccess) {
        fanMode = mode;
        publishLocked();
    }
    return r;
}

// Muda o perfil e, se ligado, acompanha as ventoinhas (Turbo = Maximo).
IOReturn AcerTurbo::changeModeLocked(UInt8 profile) {
    IOReturn r = applyProfileLocked(profile);
    if (r == kIOReturnSuccess && fanFollowsTurbo) {
        UInt8 want = (current == kProfileTurbo) ? kFanMax : kFanAuto;
        if (want != fanMode) applyFanLocked(want);
    }
    return r;
}

static void putNumber(OSDictionary *d, const char *key, UInt64 v) {
    OSNumber *n = OSNumber::withNumber((unsigned long long)v, 32);
    if (n) { d->setObject(key, n); n->release(); }
}

// MSR_RAPL_POWER_UNIT (0x606), MSR_PKG_POWER_LIMIT (0x610), MSR_PKG_ENERGY_STATUS (0x611).
// Os MSRs de pacote sao iguais em qualquer nucleo. So leitura.
void AcerTurbo::readPowerLocked(OSDictionary *dict) {
    UInt64 units = rdmsr64(0x606);
    UInt64 limit = rdmsr64(0x610);
    UInt32 energy = (UInt32)rdmsr64(0x611);

    UInt32 pu  = 1U << (units & 0xF);            // W = valor / pu
    UInt32 esu = (UInt32)((units >> 8) & 0x1F);  // J = valor / 2^esu

    putNumber(dict, "PL1W", (limit & 0x7FFF) / pu);
    putNumber(dict, "PL2W", ((limit >> 32) & 0x7FFF) / pu);
    putNumber(dict, "PLLocked", (limit >> 63) & 1);

    UInt64 nowNs;
    absolutetime_to_nanoseconds(mach_absolute_time(), &nowNs);
    if (lastEnergyNs && nowNs > lastEnergyNs) {
        UInt64 dE = (UInt32)(energy - lastEnergy);      // contador de 32 bits da a volta
        UInt64 dt = nowNs - lastEnergyNs;
        // mW = dE / 2^esu J / (dt ns / 1e9) * 1000
        UInt64 mW = ((dE * 1000000000ULL) >> esu) * 1000ULL / dt;
        putNumber(dict, "CPUPackageW", (mW + 500) / 1000);
    }
    lastEnergy = energy;
    lastEnergyNs = nowNs;
}

// Le os MSRs no nucleo em que esta rodando agora e guarda por APIC ID.
// Chamado varias vezes por varios processos, acaba cobrindo todos os nucleos.
void AcerTurbo::cpuDiagLocked() {
    UInt32 r[4];
    cpuidq(0, 0, r);
    UInt32 maxLeaf = r[0];
    cpuidq(6, 0, r);
    bool hwp = (r[0] >> 7) & 1;
    UInt32 apic = 0;
    if (maxLeaf >= 0xB) { cpuidq(0xB, 0, r); apic = r[3]; }
    const char *type = "?";
    if (maxLeaf >= 0x1A) {
        cpuidq(0x1A, 0, r);
        UInt8 t = (UInt8)(r[0] >> 24);
        type = (t == 0x40) ? "P" : (t == 0x20) ? "E" : "?";
    }

    UInt64 plat  = rdmsr64(0xCE);
    UInt64 turbo = rdmsr64(0x1AD);
    UInt64 st    = rdmsr64(0x198);
    UInt64 ctl   = rdmsr64(0x199);

    char line[200];
    if (hwp && (rdmsr64(0x770) & 1)) {
        UInt64 cap = rdmsr64(0x771);
        UInt64 req = rdmsr64(0x774);
        snprintf(line, sizeof(line),
                 "%s cur=%llu ctl=%llu | HWP cap high=%llu guar=%llu eff=%llu low=%llu | req min=%llu max=%llu des=%llu epp=0x%02llX",
                 type, (st >> 8) & 0xFF, (ctl >> 8) & 0xFF,
                 cap & 0xFF, (cap >> 8) & 0xFF, (cap >> 16) & 0xFF, (cap >> 24) & 0xFF,
                 req & 0xFF, (req >> 8) & 0xFF, (req >> 16) & 0xFF, (req >> 24) & 0xFF);
    } else {
        snprintf(line, sizeof(line), "%s cur=%llu ctl=%llu | HWP desligado",
                 type, (st >> 8) & 0xFF, (ctl >> 8) & 0xFF);
    }

    UInt32 slot = diagCount;
    for (UInt32 i = 0; i < diagCount; i++)
        if (diag[i].apic == apic) { slot = i; break; }
    if (slot == diagCount) {
        if (diagCount >= 32) return;
        diagCount++;
    }
    diag[slot].apic = apic;
    strlcpy(diag[slot].line, line, sizeof(diag[slot].line));

    // Monta colecoes NOVAS a cada chamada e publica.
    OSDictionary *cpus = OSDictionary::withCapacity(diagCount);
    if (!cpus) return;
    for (UInt32 i = 0; i < diagCount; i++) {
        char key[16];
        snprintf(key, sizeof(key), "apic%03u", diag[i].apic);
        OSString *v = OSString::withCString(diag[i].line);
        if (v) { cpus->setObject(key, v); v->release(); }
    }

    OSDictionary *out = OSDictionary::withCapacity(4);
    if (!out) { cpus->release(); return; }
    char buf[64];
    snprintf(buf, sizeof(buf), "%llu", (plat >> 8) & 0xFF);
    OSString *a = OSString::withCString(buf);
    if (a) { out->setObject("BaseRatio", a); a->release(); }
    snprintf(buf, sizeof(buf), "%llu %llu %llu %llu %llu %llu %llu %llu",
             turbo & 0xFF, (turbo >> 8) & 0xFF, (turbo >> 16) & 0xFF, (turbo >> 24) & 0xFF,
             (turbo >> 32) & 0xFF, (turbo >> 40) & 0xFF, (turbo >> 48) & 0xFF, (turbo >> 56) & 0xFF);
    OSString *b = OSString::withCString(buf);
    if (b) { out->setObject("TurboRatioLimit", b); b->release(); }
    out->setObject("CPUs", cpus);
    cpus->release();
    setProperty(kPropDiagOut, out);
    out->release();
}

// Leitura (so leitura) dos registradores de PWM de brilho da GPU NVIDIA, como o nouveau faz em GF119+:
// NV50_PDISP_SOR_PWM_DIV(or) = 0x61c080 + or*0x800, NV50_PDISP_SOR_PWM_CTL(or) = 0x61c084 + or*0x800.
// Brilho = CTL & 0x7fffffff sobre DIV. Tambem le NV_PMC_BOOT_0 (0x0) para confirmar o chip.
static void putHex(OSDictionary *d, const char *key, UInt32 v) {
    char b[16];
    snprintf(b, sizeof(b), "0x%08X", v);
    OSString *s = OSString::withCString(b);
    if (s) { d->setObject(key, s); s->release(); }
}

void AcerTurbo::gpuProbeLocked() {
    OSDictionary *out = OSDictionary::withCapacity(16);
    if (!out) return;
    IOPCIDevice *gpu = nullptr;
    if (OSIterator *it = IOService::getMatchingServices(IOService::serviceMatching("IOPCIDevice"))) {
        while (OSObject *o = it->getNextObject()) {
            IOPCIDevice *d = OSDynamicCast(IOPCIDevice, o);
            if (!d) continue;
            UInt32 id = d->configRead32(0);
            UInt32 cls = d->configRead32(8) >> 24;   // class code
            if ((id & 0xFFFF) == 0x10DE && cls == 0x03) { gpu = d; gpu->retain(); break; }
        }
        it->release();
    }
    if (!gpu) {
        putHex(out, "Erro_semGPU", 0);
    } else {
        putHex(out, "PCIID", gpu->configRead32(0));
        putHex(out, "BAR0", gpu->configRead32(0x10));
        IOMemoryMap *map = gpu->mapDeviceMemoryWithRegister(kIOPCIConfigBaseAddress0);
        if (!map) {
            putHex(out, "Erro_mapBAR0", 0);
        } else {
            volatile UInt8 *base = (volatile UInt8 *)map->getVirtualAddress();
            UInt64 len = map->getLength();
            auto rd = [&](UInt32 off) -> UInt32 {
                return (off + 4 <= len) ? *(volatile UInt32 *)(base + off) : 0xFFFFFFFF;
            };
            putHex(out, "BOOT0", rd(0x0));
            char key[24];
            for (UInt32 o = 0; o < 4; o++) {
                UInt32 div = rd(0x61c080 + o * 0x800), ctl = rd(0x61c084 + o * 0x800);
                snprintf(key, sizeof(key), "SOR%u_PWM_DIV", o); putHex(out, key, div);
                snprintf(key, sizeof(key), "SOR%u_PWM_CTL", o); putHex(out, key, ctl);
                LOG("GPU SOR%u PWM div=0x%08X ctl=0x%08X", o, div, ctl);
            }
            map->release();
        }
        gpu->release();
    }
    setProperty(kPropGPUOut, out);   // colecao nova a cada chamada
    out->release();
}

// Brilho pelo PWM do SOR que esta ativo (DIV != 0). setPct < 0 so le. Escreve CTL = 0x80000000 | DIV*pct/100,
// como o nouveau (nvd0_set_intensity). Publica AcerBacklight com o valor lido de volta.
static IOPCIDevice *findNvidiaGPU() {
    IOPCIDevice *gpu = nullptr;
    if (OSIterator *it = IOService::getMatchingServices(IOService::serviceMatching("IOPCIDevice"))) {
        while (OSObject *o = it->getNextObject()) {
            IOPCIDevice *d = OSDynamicCast(IOPCIDevice, o);
            if (!d) continue;
            if ((d->configRead32(0) & 0xFFFF) == 0x10DE && (d->configRead32(8) >> 24) == 0x03) { gpu = d; gpu->retain(); break; }
        }
        it->release();
    }
    return gpu;
}

// Brilho pelo EC, como a BIOS faz no Windows: \_SB.PC00.AWMI.WMAA(0, 1, {MODO, 0,0,0, NIVEL})
//   MODO 1 = definir (NIVEL 0..255 passa por uma tabela da BIOS e vai para EC.NPWM), MODO 0 = ler NPWM.
// (O PWM do SOR1 da GPU existe mas nao acende a tela neste notebook.) setPct < 0 so le.
IOACPIPlatformDevice *AcerTurbo::findAWMI() {
    if (awmi) return awmi;
    const IORegistryPlane *plane = IORegistryEntry::getPlane("IOACPIPlane");
    if (!plane) return nullptr;
    if (IORegistryIterator *it = IORegistryIterator::iterateOver(plane, kIORegistryIterateRecursively)) {
        while (IORegistryEntry *e = it->getNextObject()) {
            if (strcmp(e->getName(plane), "AWMI") != 0) continue;
            IOACPIPlatformDevice *d = OSDynamicCast(IOACPIPlatformDevice, e);
            if (d && d->validateObject("WMAA") == kIOReturnSuccess) { awmi = d; awmi->retain(); break; }
        }
        it->release();
    }
    LOG("brilho: AWMI.WMAA %s", awmi ? "encontrado" : "NAO encontrado");
    return awmi;
}

IOReturn AcerTurbo::wmaa(UInt8 mode, UInt32 level, UInt32 *ret) {
    IOACPIPlatformDevice *d = findAWMI();
    if (!d) return kIOReturnNoDevice;
    UInt8 buf[8] = { mode, 0, 0, 0, (UInt8)level, (UInt8)(level >> 8), 0, 0 };
    OSNumber *inst = OSNumber::withNumber(0ULL, 32);
    OSNumber *mid  = OSNumber::withNumber(1ULL, 32);
    OSData   *arg  = OSData::withBytes(buf, sizeof(buf));
    OSObject *params[3] = { inst, mid, arg };
    OSObject *out = nullptr;
    IOReturn r = (inst && mid && arg) ? d->evaluateObject("WMAA", &out, params, 3) : kIOReturnNoMemory;
    if (r == kIOReturnSuccess && ret) {
        if (OSNumber *n = OSDynamicCast(OSNumber, out)) *ret = n->unsigned32BitValue();
        else *ret = 0xFFFFFFFF;
    }
    OSSafeReleaseNULL(out); OSSafeReleaseNULL(inst); OSSafeReleaseNULL(mid); OSSafeReleaseNULL(arg);
    return r;
}

IOReturn AcerTurbo::backlightLocked(SInt32 setPct, UInt32 *outPct) {
    if (setPct >= 0) {
        UInt32 pct = (UInt32)setPct;
        if (pct < kBacklightMin) pct = kBacklightMin;
        if (pct > 100) pct = 100;
        UInt32 idx = (pct * 255 + 50) / 100;
        UInt32 rr = 0;
        IOReturn r = wmaa(1, idx, &rr);
        UInt32 npwm = 0;
        wmaa(0, 0, &npwm);
        LOG("brilho -> %u%% (indice %u, WMAA 0x%X ret %u, NPWM %u)", pct, idx, r, rr, npwm);
        if (r != kIOReturnSuccess) return r;
        backlightPct = pct;
    } else if (backlightPct == 0) {
        UInt32 npwm = 0;   // primeira leitura: estimativa pelo valor bruto do EC (0..254)
        if (wmaa(0, 0, &npwm) != kIOReturnSuccess || npwm > 0xFF) return kIOReturnNotFound;
        backlightPct = (npwm * 100 + 127) / 254;
        if (backlightPct > 100) backlightPct = 100;
    }
    if (outPct) *outPct = backlightPct;
    setProperty(kPropBacklight, (unsigned long long)backlightPct, 32);
    return kIOReturnSuccess;
}

// Procura \_SB.PC00.PEG1.PEGP.LCD0 no plano ACPI (o nub existe, mas sem driver) e registra interesse nas mensagens.
void AcerTurbo::attachLCD0() {
    const IORegistryPlane *plane = IORegistryEntry::getPlane("IOACPIPlane");
    if (!plane) { LOG("plano ACPI nao encontrado: sem teclas de brilho"); return; }
    IORegistryIterator *it = IORegistryIterator::iterateOver(plane, kIORegistryIterateRecursively);
    if (!it) return;
    while (IORegistryEntry *e = it->getNextObject()) {
        if (strcmp(e->getName(plane), "LCD0") != 0) continue;
        IORegistryEntry *parent = e->getParentEntry(plane);
        IORegistryEntry *gp = parent ? parent->getParentEntry(plane) : nullptr;
        if (!parent || !gp || strcmp(parent->getName(plane), "PEGP") != 0 || strcmp(gp->getName(plane), "PEG1") != 0) continue;
        if (IOService *svc = OSDynamicCast(IOService, e)) { lcd0 = svc; lcd0->retain(); }
        break;
    }
    it->release();
    if (!lcd0) { LOG("LCD0 nao encontrado: sem teclas de brilho"); return; }
    lcd0Notifier = lcd0->registerInterest(gIOGeneralInterest, &AcerTurbo::lcd0Message, this, nullptr);
    LOG("teclas de brilho: escutando LCD0 (%s)", lcd0Notifier ? "ok" : "falhou");
}

IOReturn AcerTurbo::lcd0Message(void *target, void *, UInt32 type, IOService *, void *arg, vm_size_t) {
    AcerTurbo *self = (AcerTurbo *)target;
    if (type == kIOACPIMessageDeviceNotification && arg && self) {
        UInt32 code = *(UInt32 *)arg;
        if (code == 0x86 || code == 0x87) self->brightnessKey(code == 0x86);
        else LOG("LCD0 notificacao 0x%X", code);
    }
    return kIOReturnSuccess;
}

// 16 degraus, como o indicador do macOS. Grava o nivel e avisa os apps (AcerModes mostra o indicador).
void AcerTurbo::brightnessKey(bool up) {
    if (!actionsEnabled || !lock) return;
    IOLockLock(lock);
    UInt32 cur = 100;
    backlightLocked(-1, &cur);
    SInt32 step = (SInt32)((cur * 16 + 50) / 100) + (up ? 1 : -1);
    if (step < 0) step = 0;
    if (step > 16) step = 16;
    SInt32 pct = (step * 100 + 8) / 16;
    UInt32 now = cur;
    backlightLocked(pct, &now);
    IOLockUnlock(lock);
    LOG("tecla brilho %s: %u%% -> %u%%", up ? "+" : "-", cur, now);
    messageClients(kIOMessageServicePropertyChange);
}

void AcerTurbo::readSensorsLocked() {
    OSDictionary *dict = OSDictionary::withCapacity(8);
    if (!dict) return;
    for (const SensorDef &s : kSensors) {
        UInt8 in[8] = { 0x01, s.id, 0, 0, 0, 0, 0, 0 };
        UInt8 out[16] = {0};
        UInt32 len = 0;
        if (callWMBH(kWMBHGetSysInfo, in, out, &len) == kIOReturnSuccess && len >= 3 && out[0] == 0) {
            UInt32 val = out[1] | ((UInt32)out[2] << 8);
            OSNumber *n = OSNumber::withNumber((unsigned long long)val, 32);
            if (n) { dict->setObject(s.key, n); n->release(); }
        }
    }
    readPowerLocked(dict);
    setProperty(kPropSensors, dict);
    dict->release();
}

void AcerTurbo::publishLocked() {
    setProperty(kPropProfile, (unsigned long long)current, 32);
    setProperty(kPropProfileName, profileName(current));
    setProperty(kPropFan, (unsigned long long)fanMode, 32);
    setProperty(kPropActions, actionsEnabled ? kOSBooleanTrue : kOSBooleanFalse);
}

void AcerTurbo::handleEvent() {
    OSNumber *arg = OSNumber::withNumber((unsigned long long)kAcerEventNotify, 32);
    OSObject *params[1] = { arg };
    OSObject *ret = nullptr;

    int brightness = 0;   // +1 / -1: tratado depois de soltar o lock (brightnessKey trava de novo)

    IOLockLock(lock);
    IOReturn r = arg ? wmi->evaluateObject("_WED", &ret, params, 1) : kIOReturnNoMemory;
    OSSafeReleaseNULL(arg);

    OSData *d = (r == kIOReturnSuccess) ? OSDynamicCast(OSData, ret) : nullptr;
    if (!d || d->getLength() < 2) {
        LOG("_WED(0xBC) falhou ou formato inesperado (0x%X)", r);
    } else {
        const UInt8 *b = (const UInt8 *)d->getBytesNoCopy();
        logBytes("evento", b, d->getLength());

        // Teclas Fn de brilho: a BIOS chama HKEV(1, 0x61/0x62) -> evento tipo 0x01 (o Notify no LCD0 nao chega).
        if (b[0] == 0x01 && b[1] == 0x61) brightness = +1;
        if (b[0] == 0x01 && b[1] == 0x62) brightness = -1;

        if (b[0] == kEventGamingKey && b[1] == kKeyTurbo) {
            LOG("tecla TURBO detectada");
            if (actionsEnabled) {
                readProfileLocked();   // pode ter mudado por outro caminho
                UInt8 next = (current == kProfileTurbo) ? lastNonTurbo : kProfileTurbo;
                changeModeLocked(next);
            } else {
                LOG("modo somente-log: nada foi alterado (adicione -acerturbo para ativar)");
            }
        }
    }
    IOLockUnlock(lock);
    OSSafeReleaseNULL(ret);
    if (brightness) brightnessKey(brightness > 0);
}

IOReturn AcerTurbo::setProperties(OSObject *properties) {
    OSDictionary *dict = OSDynamicCast(OSDictionary, properties);
    if (!dict) return kIOReturnBadArgument;

    // Sensores: so leitura, permitido sempre.
    if (OSNumber *b = OSDynamicCast(OSNumber, dict->getObject(kPropBacklight))) {
        IOLockLock(lock);
        IOReturn r = backlightLocked((SInt32)b->unsigned32BitValue(), nullptr);
        IOLockUnlock(lock);
        return r;
    }

    if (dict->getObject(kPropGPUReq)) {
        IOLockLock(lock);
        gpuProbeLocked();
        IOLockUnlock(lock);
        return kIOReturnSuccess;
    }

    if (dict->getObject(kPropDiagReq)) {
        IOLockLock(lock);
        cpuDiagLocked();
        IOLockUnlock(lock);
        return kIOReturnSuccess;
    }

    if (dict->getObject(kPropRefresh)) {
        IOLockLock(lock);
        readSensorsLocked();
        IOLockUnlock(lock);
        return kIOReturnSuccess;
    }

    if (OSNumber *f = OSDynamicCast(OSNumber, dict->getObject(kPropFan))) {
        UInt32 m = f->unsigned32BitValue();
        if (m != kFanAuto && m != kFanMax) return kIOReturnBadArgument;
        if (!actionsEnabled) {
            LOG("pedido de ventoinhas ignorado: modo somente-log (sem -acerturbo)");
            return kIOReturnNotPermitted;
        }
        IOLockLock(lock);
        LOG("app pediu ventoinhas %s", m == kFanMax ? "MAXIMO" : "Automatico");
        IOReturn r = applyFanLocked((UInt8)m);
        IOLockUnlock(lock);
        return r;
    }

    OSNumber *n = OSDynamicCast(OSNumber, dict->getObject(kPropProfile));
    if (!n) return kIOReturnUnsupported;

    UInt32 p = n->unsigned32BitValue();
    if (!validProfile(p)) {
        LOG("pedido de perfil %u ignorado (use 0, 1, 4 ou 5)", p);
        return kIOReturnBadArgument;
    }
    if (!actionsEnabled) {
        LOG("pedido de perfil %u ignorado: modo somente-log (sem -acerturbo)", p);
        return kIOReturnNotPermitted;
    }

    IOLockLock(lock);
    LOG("app pediu perfil %s", profileName((UInt8)p));
    IOReturn r = changeModeLocked((UInt8)p);
    IOLockUnlock(lock);
    return r;
}

IOService *AcerTurbo::probe(IOService *provider, SInt32 *score) {
    IOACPIPlatformDevice *dev = OSDynamicCast(IOACPIPlatformDevice, provider);
    if (!dev) return nullptr;
    if (dev->validateObject("WMBH") != kIOReturnSuccess) return nullptr;
    if (dev->validateObject("_WED") != kIOReturnSuccess) return nullptr;
    return IOService::probe(provider, score);
}

bool AcerTurbo::start(IOService *provider) {
    if (!IOService::start(provider)) return false;
    wmi = OSDynamicCast(IOACPIPlatformDevice, provider);
    if (!wmi) return false;
    lock = IOLockAlloc();
    if (!lock) return false;
    wmi->retain();

    char dummy[8];
    actionsEnabled = PE_parse_boot_argn("-acerturbo", dummy, sizeof(dummy));
    fanFollowsTurbo = !PE_parse_boot_argn("-acerturbonofan", dummy, sizeof(dummy));
    LOG("v1.2 iniciado no dispositivo WMI da Acer (acoes %s)",
        actionsEnabled ? "ATIVADAS" : "desativadas, somente log");

    IOLockLock(lock);
    readProfileLocked();
    LOG("perfil no boot: %s (0x%02X)", profileName(current), current);
    publishLocked();

    UInt32 forced = 0;
    if (actionsEnabled && PE_parse_boot_argn("acerturbo_profile", &forced, sizeof(forced))) {
        if (validProfile(forced)) {
            LOG("boot-arg acerturbo_profile=%u: aplicando no inicio", forced);
            applyProfileLocked((UInt8)forced);
        } else {
            LOG("acerturbo_profile=%u ignorado (use 0, 1, 4 ou 5)", forced);
        }
    }
    // Deixa as ventoinhas coerentes com o perfil do boot.
    if (actionsEnabled && fanFollowsTurbo && validProfile(current))
        applyFanLocked(current == kProfileTurbo ? kFanMax : kFanAuto);
    readSensorsLocked();
    IOLockUnlock(lock);
    if (OSDictionary *d = OSDynamicCast(OSDictionary, getProperty(kPropSensors)))
        if (OSNumber *a = OSDynamicCast(OSNumber, d->getObject("PL1W")))
            if (OSNumber *b = OSDynamicCast(OSNumber, d->getObject("PL2W")))
                LOG("limites da CPU no boot: PL1 %u W, PL2 %u W", a->unsigned32BitValue(), b->unsigned32BitValue());

    attachLCD0();
    registerService();
    return true;
}

void AcerTurbo::stop(IOService *provider) {
    if (lcd0Notifier) { lcd0Notifier->remove(); lcd0Notifier = nullptr; }
    OSSafeReleaseNULL(lcd0);
    OSSafeReleaseNULL(awmi);
    OSSafeReleaseNULL(wmi);
    IOService::stop(provider);
}

void AcerTurbo::free() {
    if (lock) { IOLockFree(lock); lock = nullptr; }
    IOService::free();
}

IOReturn AcerTurbo::message(UInt32 type, IOService *provider, void *argument) {
    if (type == kIOACPIMessageDeviceNotification && argument) {
        UInt32 code = *(UInt32 *)argument;
        LOG("notificacao ACPI 0x%X", code);
        if (code == kAcerEventNotify && wmi && lock) handleEvent();
        return kIOReturnSuccess;
    }
    return IOService::message(type, provider, argument);
}
