# AcerTurbo

**[Português](README.pt-BR.md)** · English

A kext and a menu bar app that bring the hardware controls of the **Acer Predator Triton 300 SE (PT316-51s)**
to macOS (Hackintosh with OpenCore):

- **TURBO key**, **performance modes** (Quiet, Balanced, Performance, Turbo) and **fans** (Auto / Max)
- **Screen brightness** from the **Fn keys** and from the menu, with the native macOS brightness indicator
- **Sensors**: CPU/GPU temperatures, fan speed, CPU power and power limits
- **Battery saver**: Quiet profile, 60 Hz and lower brightness when unplugged, everything restored on AC

> ⚠️ **Experimental.** Tested only on the PT316-51s (BIOS V1.60), macOS 26 Tahoe, OpenCore 1.x.
> Other Predator/Helios models with the same Acer firmware interfaces may work. Run the check below first.

---

## Quick start

### 1. Check that your laptop is compatible

Open **Terminal** and run:

```bash
ioreg -p IOACPIPlane -w0 | grep -E "\+-o (WMID|AWMI)"
```

- You see a line with **`WMID`** → the TURBO key, modes, fans and sensors should work.
- You also see **`AWMI`** → brightness should work too.
- Nothing appears → your laptop uses different interfaces; AcerTurbo will not work on it.

### 2. Download

Go to **[Releases](../../releases)** and download the latest `AcerTurbo-x.y.z.zip`. Unzip it. You get:

- `AcerTurbo.kext` (goes into your EFI)
- `AcerModes.app` (the menu bar app)

### 3. Install the kext

> Do this on a **USB stick EFI first**. Keep a working EFI to boot from if something goes wrong.

1. Mount your EFI partition (for example with MountEFI or `sudo diskutil mount disk0s1`).
2. Copy `AcerTurbo.kext` to `EFI/OC/Kexts/`.
3. Open your `config.plist` in **ProperTree** and use **File → OC Snapshot**. Check that `AcerTurbo.kext` is in
   **Kernel → Add** with `Enabled = True`, and that the snapshot didn't re-enable any kext you had disabled.
4. In **NVRAM → Add → 7C436110-AB2A-4BBB-A880-FE41995C9F82 → boot-args**, add **`-acerturbo`** at the end of the line,
   with a space before it. Without it, the kext only logs and changes nothing.
5. Save, **shut down** and power on.

### 4. Install the app

1. Drag `AcerModes.app` into **Applications**.
2. Open it. macOS will say it "can't be opened" because the app isn't from the App Store or notarized by Apple.
   Go to **System Settings → Privacy & Security**, scroll down, click **Open Anyway** and confirm.
3. A gauge icon appears in the menu bar. To start it automatically, tick **"Abrir ao iniciar sessão"**
   (Open at login) in the menu.

### 5. Check that it works

- Press the **TURBO key**: the menu bar icon changes to a lightning bolt and the fans speed up.
- Press **Fn + brightness up/down**: the screen brightness changes and the macOS brightness indicator appears.
- In Terminal:

  ```bash
  ioreg -r -c AcerTurbo -l | grep '"Acer'
  ```

  You should see `AcerActionsEnabled = Yes` and the current profile.

---

## Using the app

| Menu section | What it does |
|---|---|
| **Modo** | Quiet, Balanced, Performance, Turbo (the same as PredatorSense) |
| **Ventoinhas** | Fans: Automatic or Maximum |
| **Brilho da tela** | Screen brightness slider (remembered across reboots) |
| **Sensores** | CPU/GPU temperature and fan RPM, system temperature, CPU watts and PL1/PL2 limits |
| **Economia de energia** | Battery saver: switch, current state, and the battery brightness and CPU limits |

**Battery saver** (on by default): when you unplug, the app switches to the Quiet profile, sets 60 Hz and lowers
the brightness (40% by default). When you plug back in, it restores your profile, 240 Hz and your brightness.
Turn it off in the menu if you want full performance on battery.

> The "CPU limit on battery" option needs a modified HybridPM kext that isn't included here. Without it, that option
> is simply ignored and everything else still works.

The menu labels are in Portuguese for now.

---

## Troubleshooting

| Problem | What to check |
|---|---|
| Menu says **"AcerTurbo.kext não está carregado"** (not loaded) | The kext isn't in `Kernel → Add`, or isn't enabled. Check with `kextstat \| grep -i acer`. |
| Menu says **"Modo somente-log"** (log-only mode) | `-acerturbo` is missing from boot-args. |
| TURBO key / modes do nothing | Run the compatibility check above. Look at the logs: `sudo dmesg \| grep AcerTurbo`. |
| Brightness doesn't change | Your laptop has no `AWMI` device (see the compatibility check). |
| macOS won't open the app | System Settings → Privacy & Security → **Open Anyway**. |

## Uninstall

1. Quit the app (menu → **Sair**) and delete `AcerModes.app` from Applications.
2. In `config.plist`, set `AcerTurbo.kext` to `Enabled = False` (or delete it from `EFI/OC/Kexts` and run OC Snapshot),
   and remove `-acerturbo` from boot-args.
3. Shut down and power on.

## Optional boot-args

| Boot-arg | Effect |
|---|---|
| `-acerturbo` | **Required** to let the kext change anything (keys, app) |
| `acerturbo_profile=N` | Apply profile `N` at boot (0 Quiet, 1 Balanced, 4 Performance, 5 Turbo) |
| `-acerturbonofan` | Turbo does **not** change the fans |

---

## Power tips (PT316-51s + NullMoth NVIDIA driver)

- **GPU never idles with the screen on:** the NullMoth Vulkan driver keeps asking the GPU for maximum clocks.
  Adding a line **`BOOST=0`** to `/Library/GPUBundles/nvmtl/nvrm610.conf` (root-owned) and rebooting let the GPU
  idle in P8. Battery draw went from ~42 W to ~33 W, with no loss in Geekbench (Metal 72,726 → 76,289).
  See [nullmoth/nvidia-macos-driver#685](https://github.com/nullmoth/nvidia-macos-driver/issues/685).
- **Alder Lake CPU stuck at ~3.7 GHz:** XCPM uses the wrong units on hybrid P-cores. Fix it with
  [HybridPM](https://github.com/Thatisjigen/HybridPM), or set `hwp` to `off` in your CPUFriend frequency vectors.

---

## Building from source

Needs Xcode or the Command Line Tools (`xcode-select --install`).

```bash
./build.sh                       # build/AcerTurbo.kext + command-line tools
cd AcerModes && ./build.sh       # AcerModes/build/AcerModes.app
```

Command-line tools in `build/`: `backlight` (brightness), `power` (CPU watts), `battery` (total power from the battery),
`cpudiag` (per-core frequency/HWP), `gpuprobe` (GPU PWM registers, read-only).

## How it works

The Acer BIOS exposes two WMI devices.

**`\_SB.PC00.WMID`** (`_HID PNP0C14`, `_UID "APGe"`), the gaming interface:

| What | ACPI call |
|---|---|
| Key events | `Notify(WMID, 0xBC)` → `_WED(0xBC)` |
| TURBO key | event `07 04 …` |
| Fn + brightness ▲ / ▼ | event `01 61 …` / `01 62 …` |
| Set profile | `WMBH(0, 0x16, {0x0B, profile, 0…})` |
| Read profile | `WMBH(0, 0x17, {0x0B, 0…})` → `00 <profile> …` |
| Fans | `WMBH(0, 0x0E, u64)`: Auto `0x0055000F`, Max `0x00AA000F` |
| Sensors (EC) | `WMBH(0, 0x05, {0x01, id})` → `00 <lo> <hi> …` |

Profiles: `0` Quiet · `1` Balanced · `4` Performance · `5` Turbo.
Sensors: `1` CPU temp · `2` CPU fan RPM · `3` system temp · `6` GPU fan RPM · `0x0A` GPU temp.

**`\_SB.PC00.AWMI`** (`PNP0C14`, GUID `603E9613-EF25-4338-A3D0-C46177516DB7`), the screen backlight through the EC.
This is NVIDIA's "WMI EC backlight" interface, the same one Linux's `nvidia-wmi-ec-backlight` uses:

| What | ACPI call |
|---|---|
| Set brightness | `WMAA(0, 1, {1,0,0,0, level 0..255})` → BIOS table → `EC.NPWM` |
| Read brightness | `WMAA(0, 1, {0})` |

On this laptop the panel is driven by the NVIDIA GPU (Acer DDS MUX). The GPU's own PWM (SOR1) is active but does
**not** control the backlight; the EC does. The Fn keys' `Notify(LCD0, 0x86/0x87)` doesn't reach macOS, but the
WMID events `01 61` / `01 62` do.

CPU power is read-only from Intel MSRs: `0x606` units, `0x610` PL1/PL2 (+ lock bit 63), `0x611` energy counter.

The kext publishes `AcerProfile`, `AcerProfileName`, `AcerFanMode`, `AcerActionsEnabled`, `AcerSensors` and
`AcerBacklight` in the IORegistry. It accepts, through `IORegistryEntrySetCFProperties` (no root needed):
`{"AcerProfile": n}`, `{"AcerFanMode": 1|2}`, `{"AcerBacklight": 5..100}`, `{"AcerRefreshSensors": true}`,
plus the diagnostics `{"AcerCPUDiag": true}` and `{"AcerGPUProbe": true}`.

## License

MIT, see [LICENSE](LICENSE).
