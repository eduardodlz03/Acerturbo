# AcerTurbo

Português · **[English](README.md)**

Um kext e um app de barra de menus que trazem para o macOS (Hackintosh com OpenCore) os controles do
**Acer Predator Triton 300 SE (PT316-51s)**:

- **Tecla TURBO**, **modos de desempenho** (Silencioso, Balanceado, Desempenho, Turbo) e **ventoinhas** (Automático / Máximo)
- **Brilho da tela** pelas **teclas Fn** e pelo menu, com o indicador de brilho do próprio macOS
- **Sensores**: temperatura de CPU e GPU, velocidade das ventoinhas, consumo e limites de energia da CPU
- **Economia na bateria**: perfil Silencioso, 60 Hz e brilho menor ao tirar da tomada; tudo volta na tomada

> ⚠️ **Experimental.** Testado só no PT316-51s (BIOS V1.60), macOS 26 Tahoe, OpenCore 1.x.
> Outros Predator/Helios com a mesma interface da Acer podem funcionar. Faça o teste abaixo antes.

---

## Instalação rápida

### 1. Veja se o seu notebook é compatível

Abra o **Terminal** e rode:

```bash
ioreg -p IOACPIPlane -w0 | grep -E "\+-o (WMID|AWMI)"
```

- Apareceu uma linha com **`WMID`** → tecla TURBO, modos, ventoinhas e sensores devem funcionar.
- Apareceu também **`AWMI`** → o brilho também deve funcionar.
- Não apareceu nada → o seu notebook usa outra interface, e o AcerTurbo não funciona nele.

### 2. Baixe

Entre em **[Releases](../../releases)** e baixe o `AcerTurbo-x.y.z.zip` mais recente. Descompacte. Você terá:

- `AcerTurbo.kext` (vai para a EFI)
- `AcerModes.app` (o app da barra de menus)

### 3. Instale o kext

> Faça **primeiro numa EFI de pendrive**. Tenha sempre uma EFI que funciona para voltar, se algo der errado.

1. Monte a partição EFI (por exemplo com o MountEFI ou `sudo diskutil mount disk0s1`).
2. Copie o `AcerTurbo.kext` para `EFI/OC/Kexts/`.
3. Abra o `config.plist` no **ProperTree** e use **File → OC Snapshot**. Confira se o `AcerTurbo.kext` aparece em
   **Kernel → Add** com `Enabled = True`, e se o snapshot não reativou nenhum kext que você tinha desativado.
4. Em **NVRAM → Add → 7C436110-AB2A-4BBB-A880-FE41995C9F82 → boot-args**, acrescente **`-acerturbo`** no fim da linha,
   com um espaço antes. Sem ele, o kext só registra no log e não muda nada.
5. Salve, **desligue** e ligue.

### 4. Instale o app

1. Arraste o `AcerModes.app` para **Aplicativos**.
2. Abra. O macOS vai dizer que ele "não pode ser aberto", porque o app não vem da App Store nem é autenticado pela Apple.
   Vá em **Ajustes do Sistema → Privacidade e Segurança**, role até o fim, clique em **Abrir Mesmo Assim** e confirme.
3. Um ícone de velocímetro aparece na barra de menus. Para ele abrir sozinho, marque **"Abrir ao iniciar sessão"** no menu.

### 5. Confira se funcionou

- Aperte a **tecla TURBO**: o ícone vira um raio e as ventoinhas aceleram.
- Aperte **Fn + brilho**: o brilho muda e aparece o indicador de brilho do macOS.
- No Terminal:

  ```bash
  ioreg -r -c AcerTurbo -l | grep '"Acer'
  ```

  Deve aparecer `AcerActionsEnabled = Yes` e o perfil atual.

---

## Usando o app

| Seção do menu | O que faz |
|---|---|
| **Modo** | Silencioso, Balanceado, Desempenho, Turbo (os mesmos do PredatorSense) |
| **Ventoinhas** | Automático ou Máximo |
| **Brilho da tela** | Barra de brilho (o nível é lembrado depois de reiniciar) |
| **Sensores** | Temperatura e RPM de CPU e GPU, temperatura do sistema, watts e limites PL1/PL2 da CPU |
| **Economia de energia** | Chave de economia na bateria, situação atual, brilho e limite de CPU na bateria |

**Economia na bateria** (vem ligada): ao tirar da tomada, o app muda para o perfil Silencioso, põe a tela em 60 Hz e
baixa o brilho (40% por padrão). Ao ligar na tomada, volta o seu perfil, os 240 Hz e o seu brilho. Desligue no menu se
quiser desempenho total na bateria.

> A opção "teto de CPU na bateria" precisa de uma versão modificada do kext HybridPM, que não vem aqui. Sem ela,
> essa opção é ignorada e todo o resto funciona normalmente.

---

## Problemas comuns

| Problema | O que conferir |
|---|---|
| O menu diz **"AcerTurbo.kext não está carregado"** | O kext não está em `Kernel → Add` ou está desativado. Confira com `kextstat \| grep -i acer`. |
| O menu diz **"Modo somente-log"** | Falta `-acerturbo` nos boot-args. |
| Tecla TURBO / modos não fazem nada | Faça o teste de compatibilidade. Veja o log: `sudo dmesg \| grep AcerTurbo`. |
| O brilho não muda | O seu notebook não tem o dispositivo `AWMI` (veja o teste de compatibilidade). |
| O macOS não abre o app | Ajustes do Sistema → Privacidade e Segurança → **Abrir Mesmo Assim**. |

## Desinstalar

1. Feche o app (menu → **Sair**) e apague o `AcerModes.app` de Aplicativos.
2. No `config.plist`, mude o `AcerTurbo.kext` para `Enabled = False` (ou apague o kext de `EFI/OC/Kexts` e rode o
   OC Snapshot) e tire o `-acerturbo` dos boot-args.
3. Desligue e ligue.

## Boot-args opcionais

| Boot-arg | Efeito |
|---|---|
| `-acerturbo` | **Obrigatório** para o kext poder mudar alguma coisa (teclas, app) |
| `acerturbo_profile=N` | Aplica o perfil `N` no boot (0 Silencioso, 1 Balanceado, 4 Desempenho, 5 Turbo) |
| `-acerturbonofan` | O Turbo **não** mexe nas ventoinhas |

---

## Dicas de energia (PT316-51s + driver NVIDIA NullMoth)

- **A GPU nunca entra em repouso com a tela ligada:** o driver Vulkan do NullMoth fica pedindo clock máximo à GPU.
  Acrescentar a linha **`BOOST=0`** em `/Library/GPUBundles/nvmtl/nvrm610.conf` (arquivo do root) e reiniciar deixou a
  GPU em repouso (P8). O consumo na bateria caiu de ~42 W para ~33 W, sem perder desempenho no Geekbench
  (Metal 72.726 → 76.289). Veja [nullmoth/nvidia-macos-driver#685](https://github.com/nullmoth/nvidia-macos-driver/issues/685).
- **CPU Alder Lake presa em ~3,7 GHz:** o XCPM usa a unidade errada nos P-cores híbridos. Corrija com o
  [HybridPM](https://github.com/Thatisjigen/HybridPM), ou com `hwp` = `off` nos frequency vectors do CPUFriend.

---

## Compilar a partir do código

Precisa do Xcode ou das Command Line Tools (`xcode-select --install`).

```bash
./build.sh                       # build/AcerTurbo.kext + ferramentas de linha de comando
cd AcerModes && ./build.sh       # AcerModes/build/AcerModes.app
```

Ferramentas em `build/`: `backlight` (brilho), `power` (watts da CPU), `battery` (consumo total pela bateria),
`cpudiag` (frequência/HWP por núcleo), `gpuprobe` (registradores de PWM da GPU, só leitura).

Os detalhes técnicos (chamadas ACPI, propriedades do IORegistry) estão na seção **How it works** do
[README em inglês](README.md#how-it-works).

## Licença

MIT, veja [LICENSE](LICENSE).
