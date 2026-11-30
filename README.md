# AcerTurbo

Kext + app de barra de menus que trazem para o macOS (Hackintosh com OpenCore) os recursos do
Acer Predator Triton 300 SE (**PT316-51s**):

- **Tecla TURBO**, **modos de desempenho** e **ventoinhas** (Automático / Máximo)
- **Brilho da tela**: pelas **teclas Fn** e pelo menu, com o indicador nativo do macOS
- **Sensores**: temperaturas, RPM das ventoinhas, watts e limites PL1/PL2 da CPU
- **Economia automática na bateria**: perfil Silencioso, 60 Hz, brilho reduzido e teto de CPU (com HybridPM)

> ⚠️ Experimental. Testado só no PT316-51s, BIOS V1.60, macOS 26.7.3 Tahoe, GPU NVIDIA pelo driver NullMoth.
> Outros Predator/Helios com os mesmos dispositivos WMI (`PNP0C14`, métodos `WMBH` e `WMAA`) podem funcionar,
> mas não foram testados.

## Como funciona

A BIOS da Acer expõe dois dispositivos WMI:

**`\_SB.PC00.WMID`** (`_HID PNP0C14`, `_UID "APGe"`), a interface "gaming":

| O quê | Chamada ACPI |
|---|---|
| Eventos (teclas) | `Notify(WMID, 0xBC)` → `_WED(0xBC)` |
| Tecla TURBO | evento `07 04 …` |
| Fn + brilho ▲ / ▼ | evento `01 61 …` / `01 62 …` |
| Definir perfil | `WMBH(0, 0x16, {0x0B, perfil, 0…})` |
| Ler perfil | `WMBH(0, 0x17, {0x0B, 0…})` → `00 <perfil> …` |
| Ventoinhas | `WMBH(0, 0x0E, u64)`: Auto `0x0055000F`, Máximo `0x00AA000F` |
| Sensores (EC) | `WMBH(0, 0x05, {0x01, id})` → `00 <lo> <hi> …` |

Perfis: `0` Silencioso · `1` Balanceado · `4` Desempenho · `5` Turbo.
Sensores: `1` temp. CPU · `2` RPM CPU · `3` temp. sistema · `6` RPM GPU · `0x0A` temp. GPU.

**`\_SB.PC00.AWMI`** (`PNP0C14`, GUID `603E9613-EF25-4338-A3D0-C46177516DB7`), o brilho da tela pelo EC.
É a interface "WMI EC backlight" da NVIDIA, a mesma do driver Linux `nvidia-wmi-ec-backlight`:

| O quê | Chamada ACPI |
|---|---|
| Definir brilho | `WMAA(0, 1, {1,0,0,0, nível 0..255})` → tabela da BIOS → `EC.NPWM` |
| Ler brilho | `WMAA(0, 1, {0})` |

> Neste notebook a tela fica na GPU NVIDIA (MUX DDS). O PWM da própria GPU (SOR1) existe, mas **não**
> controla a luz da tela; quem controla é o EC. O `Notify(LCD0, 0x86/0x87)` das teclas Fn também não chega
> ao macOS, mas os eventos `01 61`/`01 62` do WMID chegam.

Energia da CPU (só leitura, MSRs Intel): `0x606` unidades, `0x610` limites PL1/PL2 (+ trava, bit 63),
`0x611` contador de energia → watts do pacote.

## Kext

- Tecla **TURBO** alterna entre Turbo e o último modo não-Turbo. Turbo põe as ventoinhas no **Máximo**;
  sair volta ao **Automático**.
- Teclas **Fn de brilho** mudam o brilho em 16 degraus (mínimo 5%) e avisam os apps.
- Publica no IORegistry: `AcerProfile`, `AcerProfileName`, `AcerFanMode`, `AcerActionsEnabled`, `AcerSensors`,
  `AcerBacklight`.
- Aceita via `IORegistryEntrySetCFProperties` (sem senha):
  `{"AcerProfile": n}`, `{"AcerFanMode": 1|2}`, `{"AcerBacklight": 5..100}`, `{"AcerRefreshSensors": true}`;
  diagnóstico: `{"AcerCPUDiag": true}`, `{"AcerGPUProbe": true}`.

### Boot-args

| Boot-arg | Efeito |
|---|---|
| *(nenhum)* | Só registra eventos no log; não muda nada |
| `-acerturbo` | Ativa as ações (teclas, app) |
| `acerturbo_profile=N` | Aplica o perfil `N` (0, 1, 4 ou 5) no boot |
| `-acerturbonofan` | Turbo **não** mexe nas ventoinhas |

### Compilar e instalar

Precisa do Xcode ou das Command Line Tools (`xcode-select --install`).

```bash
./build.sh
```

1. Copie `build/AcerTurbo.kext` para `EFI/OC/Kexts` (**teste primeiro num pendrive**).
2. ProperTree → **File > OC Snapshot** (confira se os outros kexts continuam com o `Enabled` certo).
3. Em `NVRAM > Add > 7C436110-AB2A-4BBB-A880-FE41995C9F82 > boot-args`, acrescente `-acerturbo`.
4. Desligue e ligue.

Logs e estado:

```bash
sudo dmesg | grep AcerTurbo
ioreg -r -c AcerTurbo -l | grep '"Acer'
```

O `build.sh` também gera ferramentas de linha de comando em `build/`:
`backlight` (brilho), `power` (watts da CPU), `battery` (consumo total pela bateria),
`cpudiag` (frequência/HWP por núcleo) e `gpuprobe` (registradores de PWM da GPU, só leitura).

## App AcerModes

App de barra de menus, sem ícone no Dock.

- **Modo:** Silencioso, Balanceado, Desempenho, Turbo
- **Ventoinhas:** Automático / Máximo
- **Brilho da tela:** barra deslizante. O nível é lembrado e reaplicado ao abrir o app; as teclas Fn mostram o
  indicador de brilho do macOS.
- **Sensores:** temperatura e RPM de CPU e GPU, temperatura do sistema, watts e limites PL1/PL2 da CPU
- **Economizar automaticamente na bateria** (liga sozinho ao tirar da tomada e desfaz na tomada):

| Situação | Teto CPU* | Perfil | Tela | Brilho |
|---|---|---|---|---|
| Tomada | sem teto | o seu | 240 Hz | o seu |
| Bateria | 2,0 GHz | Silencioso | 60 Hz | 40% (ajustável) |
| Bateria + Pouca Energia | 1,6 GHz | Silencioso | 60 Hz | 40% (ajustável) |

\* O teto de CPU usa o sysctl `debug.hybridpm.cap` de um fork do
[HybridPM](https://github.com/Thatisjigen/HybridPM) (1.1+). Sem ele, o resto funciona e o teto é ignorado.

```bash
cd AcerModes
./build.sh
cp -R build/AcerModes.app /Applications/
open /Applications/AcerModes.app
```

No menu há a opção **Abrir ao iniciar sessão**.

## Dicas de energia (PT316-51s + NullMoth)

- **GPU presa em P3 com a tela ligada:** o driver Vulkan do NullMoth renova um "boost" a cada envio de trabalho,
  e com a tela ligada a GPU nunca entra em repouso. Acrescentar a linha `BOOST=0` em
  `/Library/GPUBundles/nvmtl/nvrm610.conf` (arquivo do root) e reiniciar deixou a GPU em P8 parada. O notebook
  caiu de ~42 W para ~33 W na bateria, sem perder desempenho (Geekbench 7 Metal 72.726 → 76.289).
- **CPU presa em ~3,7 GHz (Alder Lake):** o XCPM usa a unidade errada nos P-cores. Corrija com o HybridPM ou com
  `hwp` = `off` nos frequency vectors do CPUFriend.

## Licença

MIT — veja [LICENSE](LICENSE).
