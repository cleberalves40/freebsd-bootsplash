# Design: MVP FreeBSD bootsplash estilo Gentoo/Plymouth (testável)

| Campo | Valor |
|-------|--------|
| **Autor** | Cleber Alves (rascunho assistido) |
| **Data** | 2026-12-03 |
| **Status** | Draft (rev. 4 — decisões de OQ do usuário); copiado para o repo na PR-0 |
| **Host de referência** | Laptop FreeBSD amd64 UEFI: kernel **15.2-STABLE** / userland **15.1-STABLE** (`freebsd-version -ku`), `kern.vty=vt`, Intel i915 (`i915kms` → `drmfb`), ZFS + `bectl`, desktop Hyprland/Quickshell |
| **Escopo** | MVP / Minimum Viable Test — não paridade Plymouth |

---

## Overview

O splash moderno do FreeBSD (`boot_mute` + PNG RGBA via `splash=` no loader) cobre apenas um **logo estático** enquanto o kernel está em `RB_MUTE`. Não há tema animado, barra de progresso de serviços `rc`, nem handoff gráfico estável através da troca **efifb → drmfb** típica deste laptop Intel. Upstream discutiu GIF/spinner no `vt(4)`, mas animação in-kernel é difícil; no Linux isso vive em early userspace (Plymouth).

Este documento define o **esqueleto de design do MVP testável**: um agente leve em **userspace** que, após `mountroot`, consome eventos de progresso (simulados ou reais) via FIFO e os apresenta na console. O **primeiro teste (Test #1)** prova o caminho `rc.d` + FIFO + texto em **vt** com recuperação por BE — **sem** exigir blit de PNG. Tema gráfico PNG + barra fica no **Test #2 / PR-4** (backend DRM). Tudo com drop-ins reversíveis — sem editar de forma irreversível a instalação de produção.

---

## Background & Motivation

### Estado atual verificado no host

- UEFI + `VT(efifb): resolution 1920x1080`; depois `VT: Replacing driver "efifb" with new "drmfb"` quando `i915kms` sobe (`kld_list` inclui `i915kms`, carregado por `/etc/rc.d/kld` **antes** de `FILESYSTEMS`).
- Sem `/dev/fb0` clássico; framebuffer userspace via `/dev/dri/card0` (DRM). Há ruído `Atomic update failure on pipe A` no dmesg.
- Splash stock: `boot_mute="YES"` + `splash="/boot/images/….png"` (+ opcional `shutdown_splash`). PNG 8bpc RGBA, tamanho ≤ framebuffer.
- Experimento com `/boot/loader.conf.d/splash-test.conf` foi **revertido**; `/boot/loader.conf.d/` mantém só `cloudbsd-console.conf` (paleta vt Selenized) e `iwlwifi-ax210.conf`. Preferência clara por drop-ins.
- `kenv` reflete o boot **em execução**, não o próximo. Após revert de splash-test, `kenv boot_mute` pode ainda ser `YES` nesta sessão mesmo com loader limpo — **não** usar `kenv` como gate de abort; o preflight olha a **config do próximo boot** (ver checklist).
- Legacy `splash_bmp` / `splash_pcx` / `bitmap_load` são era `syscons` (ainda citados em `/boot/defaults/loader.conf`) — **fora de escopo** (host usa `vt`).
- `pkg search plymouth` vazio (sem pacote Plymouth). Helpers tipo `bsd-splash-changer` são legados BMP/PCX.
- Datasets: `/` e `/usr/local` e `/var/run` estão em `zroot/ROOT/<BE>` (BE-local). Não há `zroot/var/run` separado neste host.
- Desktop alvo: projeto `desktop-wayland-hypr` (Hyprland + Quickshell; login Ly/TTY). Opt-in de splash via `--bootsplash` (PR-6b); enable permanece NO até o Test Plan.
- Workspace da conversa (`freebsd-podman-apps`) é stack Podman/Graylog — domínio ortogonal ao boot UX do host.
- `sshd_enable=YES` no host (canal de recuperação).

### Dor

| Necessidade (estilo Gentoo/Plymouth) | FreeBSD vt splash hoje |
|--------------------------------------|-------------------------|
| Tema + animação leve | Só PNG estático |
| Progresso de serviços no boot | Texto `rc` (ou silêncio com `boot_mute`) |
| Sobrevive à troca de framebuffer | Logo some / console muda em `efifb→drmfb` |
| Teste seguro e reversível | Qualquer erro no caminho gráfico pode “cegar” o boot |

### Motivação do MVP

Entregar um **primeiro teste manual** que prove: (1) agente sobe cedo o bastante via `rc.d`; (2) progresso **texto** via FIFO aparece na vt; (3) a máquina permanece recuperável via BE âncora / remoção de enable. Sem isso, investimento em tema PNG/DRM é especulação.

---

## Goals & Non-Goals

### Goals (MVP / Test #1)

1. Definir fases claras: o que entra no MVP Test #1 vs Test #2 (DRM) vs depois.
2. Arquitetura de um **agente userspace** leve (progresso fake ou real pós-`mountroot`).
3. Tratar explicitamente o risco **DRM pós-handoff** (e path opcional de `kldload` tardio) no Intel i915 deste laptop.
4. Teste **reversível/seguro**: BE âncora (`bectl create` **sem** activate prematuro) + drop-ins; `/usr/local` é BE-local.
5. **Plano de teste manual #1** (vt-texto) sem trancar a máquina + contrato MVP explícito.
6. Esboço de **formato de tema** (PNG+TOML para PR-2/PR-4; Test #1 não renderiza PNG).
7. **Interface agente ↔ rc** = FIFO, com racional.
8. Local de repositório recomendado + racional.
9. Seções obrigatórias: **Key Decisions**, **Open Questions**, **PR Plan**.

### Non-Goals (adiados)

- Prompt gráfico GELI / senha de disco.
- Polimento de handoff para Wayland/Ly (fade, seamless seat) — PR-6.
- Port completo de temas Plymouth / motor de script Plymouth. Ver estudo formal: [`PLYMOUTH-PORT-SPIKE.md`](PLYMOUTH-PORT-SPIKE.md).
- Loader BIOS/legacy / VBE; caminho só UEFI + `vt`.
- Animação in-kernel no `vt(4)` (GIF spinner upstream) como dependência do MVP.
- Integração em `desktop-wayland-hypr` antes da PR-6 (opt-in via pkg/fetch depois; nunca obrigatória em PR-0…PR-3).
- **Shutdown splash / `rc.shutdown`** — fora do MVP; decisão de produto só na Fase 2/3. Não entra em Test #1 nem PR-0…PR-3.
- **Blit de PNG / barra gráfica no Test #1** — isso é Test #2 / PR-4.
- Marca **CloudBSD** em assets de tema (tema inicial = FreeBSD orb apenas).

---

## Fases do produto

```mermaid
flowchart LR
  P0[Fase 0 - Baseline quiet PNG] --> P1[Fase 1 - MVP Test vt-texto]
  P1 --> P1b[Fase 1.1 - DRM tema PNG]
  P1b --> P2[Fase 2 - Progresso rc real]
  P2 --> P3[Fase 3 - Handoff DM]
  P3 --> P4[Fase 4 - Opcional GELI / polish]
```

| Fase | Entrega | Critério de “feito” |
|------|---------|---------------------|
| **0 – Baseline** | Documentar/reaplicar quiet splash stock via drop-in; sem agente | Reboot mostra logo; `rm` do drop-in reverte |
| **1 – MVP Test (Test #1)** | Agente userspace **backend vt** + FIFO + progresso **simulado** texto; `rc.d` early não-bloqueante; BE âncora | No reboot, vê-se linhas `MSG` / percentual texto; login alcançável; rollback por BE funciona |
| **1.1 – DRM (Test #2)** | Backend DRM/KMS desenha PNG + barra; `auto` com fallback vt | Tema gráfico visível; reinit/fallback documentado; sem `boot_mute` no 1º teste DRM |
| **2 – Progresso real** | Emissores a partir de `rc` (wrappers ou hook fino); **avaliar** se shutdown entra aqui | Lista de serviços relevantes reflete boot real |
| **3 – Handoff DM** | Quit limpo / drop DRM master antes de Ly/getty; Esc → verbose; opt-in desktop (PR-6) | Sem flicker grave; seatd/Ly conseguem o master |
| **4 – Extra** | GELI UI, pacote ports; shutdown **somente se** decidido na Fase 2/3 | Fora do MVP (Test #1 / PR-0…PR-3) |

O **Minimum Viable Test** = Fase 1 (Test #1) com plano manual executado uma vez com sucesso e rollback validado. **Não** exige PNG na tela.

---

## MVP Test contract (Test #1)

Contrato implementável para PR-3 / primeiro reboot — o que conta como sucesso e o que fica de fora.

| Item | Valor |
|------|--------|
| **Inputs** | `bootsplash_enable=YES`, `bootsplash_backend=vt`, FIFO `/var/run/bootsplash.fifo`; `bootsplash_theme` **opcional** (backend vt **ignora** assets; ver Componentes) |
| **Processos** | `rc.d` inicia `bootsplashd` em **background** (`daemon(8)` + pidfile); inicia `fake-progress.sh` em **background** com timeout rígido (15–30s) que termina em `QUIT` |
| **UX console** | Apenas texto: linhas `MSG …` e/ou `PROGRESS n%` na console vt (paleta Selenized já carregada via `cloudbsd-console.conf` se presente). **Sem** background PNG, logo blit ou barra gráfica |
| **Console ownership** | Agente escreve em `/dev/console` ou `ttyv0` (vconsole ativa); **não** atrasa `LOGIN`/getty — getty pode subir em paralelo; após `QUIT` o agente para de escrever |
| **Timing** | Fake progress ~15–30s; se o FIFO/agente morrer, `rc` **não** falha |
| **Preflight** | Ver checklist: gate = **config do próximo boot** (sem `boot_mute=YES` ativo em loader.conf / loader.conf.d; sem drop-ins quiet/splash-test). `kenv` atual é só informativo |
| **Rollback** | `sysrc bootsplash_enable=NO` **ou** `bectl activate <BE_ANCORA> && reboot` (nome anotado no create) |
| **Fora deste reboot** | DRM, PNG, `boot_mute` no próximo boot, progresso rc real, Ly handoff, `bootsplash_quit_on=LOGIN`, tema obrigatório |

---

## Proposed Design

### Repositório recomendado

**Recomendação: repositório standalone**  
`/home/cleber/Documents/DEVEL/freebsd-bootsplash`  
(GitHub sugerido: `cleberalves40/freebsd-bootsplash`)

| Opção | Prós | Contras |
|-------|------|---------|
| **A. Standalone `freebsd-bootsplash` (escolhida)** | Ciclo de vida/boot/DRM isolado; versionamento SemVer próprio; não polui Podman nem Hyprland; fácil BE-test sem acoplar `install.sh` | Mais um repo para manter |
| B. Dentro de `desktop-wayland-hypr` | Mesmo “produto desktop” do host | Repo hoje é bootstrap Wayland pós-login; misturar early-boot aumenta risco de regressão no instalador |
| C. Dentro de `freebsd-podman-apps` | Workspace da conversa | Domínio errado (apps/jails/Graylog) |

**Integração (decidido):** repo standalone **agora**; consumo futuro via **pkg ou fetch**. `desktop-wayland-hypr` só ganha opt-in depois (**PR-6**), nunca no caminho PR-0…PR-3.

### Datasets BE-local vs compartilhados (host)

| Caminho | Dataset típico neste host | Implicação para teste |
|---------|---------------------------|------------------------|
| `/`, `/usr/local`, `/var/run`, `/etc` | `zroot/ROOT/<BE>` | Install + `sysrc` na BE **em execução** afetam só essa BE; clone criado com `bectl create` congela o estado **no momento do create** |
| Home / outros datasets | Fora do ROOT BE (quando existirem) | Não entram no rollback de BE |

**Receita BE canônica (A) — usar em Rollout e Test #1:**

1. Anotar BE ativa: `bectl list` (ex.: `01DEZ2026`).
2. Criar âncora com nome **único** (evita colisão em re-testes):
   ```sh
   BE_ANCORA="pre-bootsplash-mvp-$(date +%Y%m%d%H%M)"
   doas bectl create "$BE_ANCORA"   # NÃO activate
   echo "$BE_ANCORA" >> ~/bootsplash-test-notes.txt   # gravar para rollback
   ```
   Se preferir nome fixo `pre-bootsplash-mvp` e ele **já existir**: renomear (`bectl rename`) ou destruir só após confirmar que não é a âncora ainda necessária — nunca reutilizar às cegas.
3. Instalar e `sysrc` na BE **ainda em execução** (é onde `/usr/local` está montado).
4. Reboot na **mesma** BE (já ativa) para exercitar o agente.
5. Rollback: `doas bectl activate "$BE_ANCORA" && reboot` (usar o nome gravado nas notas).

**Não usar** no Test #1: `bectl create && bectl activate` seguido de install no sistema ainda rodando na BE antiga — o próximo boot sobe o clone **sem** os arquivos instalados depois do `create`.

Alternativas válidas (não preferidas aqui): (B) `bectl mount` + install no mount + umount + activate; (C) create+activate+reboot numa clone idêntica, **depois** install, **depois** segundo reboot.

### Arquitetura lógica

```mermaid
sequenceDiagram
  participant Loader as loader(8) UEFI
  participant VT as vt / drmfb
  participant Kernel as kernel + mountroot
  participant KLD as rc.d/kld i915kms
  participant RC as /etc/rc
  participant Agent as bootsplashd
  participant FIFO as /var/run/bootsplash.fifo
  participant Fake as fake-progress.sh

  Loader->>VT: splash PNG opcional Fase 0 only
  KLD->>VT: efifb→drmfb (antes de FILESYSTEMS neste host)
  Kernel->>RC: mountroot + FILESYSTEMS
  RC->>Agent: rc.d bootsplash via daemon(8) background
  Agent->>FIFO: mkdir -p; mkfifo; escuta
  RC->>Fake: daemon + timeout → MSG/PROGRESS/QUIT
  Fake->>FIFO: linhas de protocolo
  alt backend vt Test #1
    Agent->>VT: escreve texto MSG/PROGRESS
  else backend drm Test #2
    Agent->>VT: blit PNG + barra via card0
  end
  Fake->>FIFO: QUIT
  Agent->>Agent: cleanup; libera console; exit 0
```

### Componentes

1. **`bootsplashd`** (agente)  
   - **Linguagem MVP (PR-1/PR-3):** `/bin/sh` ou C mínimo — FIFO + escrita texto em console. **Sem** SDL2/libdrm no caminho do Test #1.  
   - **PR-4:** C ou SDL2 KMSDRM / libdrm para blit PNG.  
   - Sobe via `/usr/local/etc/rc.d/bootsplash`.  
   - **Backend `vt`:** **ignora** diretório de tema / PNG / geometria de `theme.toml`. Pode rodar com `bootsplash_theme` unset ou apontando para path inexistente — no máximo loga o nome do tema. **Não** deve `exit` por tema ausente/quebrado.  
   - **Backend `drm`:** lê `/usr/local/share/freebsd-bootsplash/themes/<nome>/` (`theme.toml` + PNG).  
   - Backends:
     - **`vt` (Test #1 / fallback):** texto em console; percentual como string; paleta vt já configurada pelo loader drop-in de cores se existir.
     - **`drm` / `auto` (Test #2):** KMS/DRM sobre `/dev/dri/card0`; em falha → vt.

2. **`rc.d/bootsplash`** — contrato de não bloquear o boot  
   - `PROVIDE: bootsplash`  
   - `REQUIRE: FILESYSTEMS` (garante root R/W; `/usr/local/etc/rc.d` só entra no pass **pós-`FILESYSTEMS`** do `/etc/rc`)  
   - `BEFORE: LOGIN` (ordenação; **não** significa “espera QUIT”)  
   - `KEYWORD: nojail`  
   - `start`:  
     1. `mkdir -p` no dir do FIFO; cria FIFO se necessário.  
     2. Inicia `bootsplashd` com `/usr/sbin/daemon -p /var/run/bootsplash.pid …` (padrão local semelhante a serviços como `seatd`).  
     3. Se `bootsplash_fake_progress=YES` (default YES no sample de teste): inicia `fake-progress.sh` também via `daemon`, com **timeout** interno (ex. 20s) e `QUIT` no fim.  
     4. `start` retorna **imediatamente** (não espera FIFO/`QUIT`). Falha ao lançar → log + `return 0` (não-fatal).  
   - `stop`: envia `QUIT` se FIFO existir; `kill` via pidfile como fallback.  
   - `bootsplash_enable` default **`NO`**.

3. **Cliente / emissor**  
   - `bootsplash-client` (script sh no MVP) escreve linhas no FIFO.  
   - `tools/fake-progress.sh`: 5–10 `MSG`/`PROGRESS`, depois `QUIT`; hard timeout.  
   - Fase 2: wrappers leves ou hooks — não no Test #1.

4. **Drop-ins de loader (opcional Fase 0)**  
   - `/boot/loader.conf.d/bootsplash-quiet.conf` — **fora** do Test #1.  
   - Removível com `doas rm`.

### Protocolo FIFO (MVP)

Caminho padrão: `/var/run/bootsplash.fifo`.  
Após `REQUIRE: FILESYSTEMS` neste host, `/var/run` já está no root BE montado. O daemon faz `mkdir -p "$(dirname "$fifo")"`. Fallback `/tmp/bootsplash.fifo` **somente** se `/var/run` estiver ausente/quebrado (não pelo motivo “dataset var separado” — inexistente aqui).

| Comando | Semântica |
|---------|-----------|
| `PROGRESS <0-100>` | Backend vt: imprime percentual texto; DRM: atualiza barra |
| `MSG <texto>` | Linha de status |
| `VERBOSE` | Para de “possuir” a saída visual; console legível (Esc no agente DRM também, spike em OQ) |
| `QUIT` | Encerra agente de forma limpa |
| `PING` | Resposta opcional em log; health check |

Formato: uma linha UTF-8 por comando, `\n` terminador. Desconhecido → log + ignore.

**Quem emite `QUIT` no Test #1:** `fake-progress.sh` (obrigatório), não um hook mágico em `LOGIN`.  
**`bootsplash_quit_on`:** **removido do sample MVP**; reaparece na PR-6 como script/post-hook explícito se necessário — não como semântica oculta no `rc.d`.

**Racional da escolha FIFO (vs syslog vs wrappers-only):**

| Abordagem | Prós | Contras | MVP? |
|-----------|------|---------|------|
| **FIFO nomeado** | Igual busybox `fbsplash` / ideia Plymouth; testável com `echo`; desacopla emissor do desenho | Precisa root R/W e processo ouvinte | **Sim — escolhida** |
| Parse de syslog/`rc` output | Zero mudança nos scripts | Frágil, ruidoso, timing ruim, encoding | Não no MVP |
| Wrappers em cada `rc.d` | Progresso “verdadeiro” | Invasivo; difícil reverter; muitos arquivos | Fase 2, incremental |
| `devd`/notify | Elegante | Não cobre bem progresso de `rc` shell | Depois |

### Tratamento efifb → drmfb

**Sintoma no host:** `VT(efifb)` 1920×1080 no início; após `i915kms` (via `kld_list` / `rc.d/kld`, **antes** de `FILESYSTEMS`), `VT: Replacing driver "efifb" with new "drmfb"`. Ruído `Atomic update failure on pipe A` recorrente.

**Implicação para `/usr/local/etc/rc.d/bootsplash`:** quando o agente sobe, o handoff **já ocorreu na maioria dos boots** com `i915kms` em `kld_list`. O risco vivo no Test #2 não é “agente desenha em efifb e depois i915 aparece”, e sim:

1. **Pós-handoff:** falhas atomic/modeset, master DRM exclusivo vs vt, e conflito posterior com seatd/Ly/Hyprland se o master não for liberado no `QUIT` (PR-6).  
2. **Path opcional:** `kldload` tardio de DRM (sem módulo em `kld_list`) ainda exige reopen/reinit.

```mermaid
stateDiagram-v2
  [*] --> OptionalQuietPNG: loader splash Fase 0
  OptionalQuietPNG --> AgentStart: rc.d bootsplash pós-FILESYSTEMS
  AgentStart --> BackendSelect: bootsplash_backend
  BackendSelect --> VtText: vt ou fallback
  BackendSelect --> ProbeDRM: drm|auto
  ProbeDRM --> DRMSurface: card0 OK
  ProbeDRM --> VtText: erro
  DRMSurface --> ReinitDRM: ENODEV/EIO/atomic fail
  ReinitDRM --> DRMSurface: reabre card0
  ReinitDRM --> VtText: falha N vezes
  VtText --> ExitClean: QUIT
  DRMSurface --> ExitClean: QUIT drop master
```

Mitigações:

1. Test #1 só `vt` — não depende de DRM master.  
2. Test #2: reopen/reinit; fallback vt; **sem** `boot_mute` no primeiro DRM test.  
3. No `QUIT` DRM: liberar master de forma explícita (detalhe na PR-4/PR-6).  
4. Kill switch Esc → `VERBOSE` (spike).  
5. BE âncora obrigatória antes do enable.  
6. Flag `bootsplash_backend="drm|vt|auto"`.

**Severidade:** Alta se DRM falhar com `boot_mute` ativo (tela preta). Mitigação: preflight + SSH + BE.

### Formato de tema (esboço)

Uma única fonte declarativa no MVP: **`theme.toml`**. Sem `progress.json`.

**Branding (decidido):** só **FreeBSD orb oficial** (BSD/trademark-safe). Usar `/boot/images/freebsd-logo-rev.png` (e correlatos já no base) ou derivadas permitidas. **Sem** marca CloudBSD no tema inicial.

```text
/usr/local/share/freebsd-bootsplash/themes/freebsd-orb-mvp/
  theme.toml          # metadados + geometria; paths podem apontar a /boot/images/
  # background/logo: preferir referência ao orb oficial; cópia local só se necessário
  #   ex.: logo = "/boot/images/freebsd-logo-rev.png"
  spinner/            # opcional PR-4+ (derivado do orb, se houver)
  README.md           # nota de trademark FreeBSD / origem dos assets
```

Exemplo `theme.toml`:

```toml
name = "freebsd-orb-mvp"
version = 1
# Coordenadas em pixels do framebuffer nativo; usadas pelo backend DRM
# Preferir paths do base; não embutir marca de terceiros
background = ""                                 # sólido/bar only no MVP gráfico, ou PNG derivado permitido
logo = "/boot/images/freebsd-logo-rev.png"      # orb oficial no host
logo_anchor = "center"
logo_offset_x = 0
logo_offset_y = -80
message_x = 96
message_y = 920
message_color = "#cad8d9"
bar_x = 480
bar_y = 980
bar_w = 960
bar_h = 12
bar_fg = "#4695f7"
bar_bg = "#103c48"
spinner_dir = "spinner"
spinner_fps = 10
# Cores podem alinhar à paleta vt do host (ex. Selenized em cloudbsd-console.conf) sem usar marca CloudBSD no tema
```

**PR-2** pode criar `themes/freebsd-orb-mvp/` com `theme.toml` apontando ao orb em `/boot/images/`; PNGs próprios CloudBSD **fora de escopo**. No Test #1 o backend vt **não** lê o tema (opcional).  
**Mínimo visual DRM (Test #2):** orb oficial + barra + `MSG`. Sem motor de script Plymouth.

### Layout sugerido do repositório

```text
freebsd-bootsplash/
  README.md
  LICENSE
  VERSION
  docs/
    DESIGN.md
    TEST-PLAN.md
  src/
    bootsplashd/            # PR-3: sh ou C vt-texto; PR-4: DRM
    client/                 # bootsplash-client (sh no MVP)
  rc.d/
    bootsplash
  themes/
    freebsd-orb-mvp/
  tools/
    fake-progress.sh
    install-dropins.sh
    rollback.sh
  configs/
    rc.conf.d-bootsplash.sample
    loader.conf.d-bootsplash-quiet.sample
  tests/
    protocol-smoke.sh
    README-manual.md
```

### Interfaces críticas (esboço)

```sh
# /usr/local/etc/rc.conf.d/bootsplash (sample MVP)
bootsplash_enable="NO"
bootsplash_backend="vt"              # Test #1; depois auto|drm
# bootsplash_theme — opcional no backend vt (ignorado); obrigatório só no DRM (PR-4)
# bootsplash_theme="freebsd-orb-mvp"
bootsplash_fifo="/var/run/bootsplash.fifo"
bootsplash_fake_progress="YES"     # Test #1; desligar na Fase 2
bootsplash_fake_progress_timeout="20"
# bootsplash_quit_on — NÃO no MVP; ver PR-6
```

```sh
# Pseudocódigo bootsplashd vt (MVP)
mkdir -p "$(dirname "$fifo")"
[ -p "$fifo" ] || mkfifo -m 0600 "$fifo"
exec 3<>"$fifo"
while IFS= read -r line <&3; do
  case "$line" in
    PROGRESS*) printf '%s\n' "$line" >/dev/console ;;
    MSG*)      printf '%s\n' "$line" >/dev/console ;;
    VERBOSE)   break ;;
    QUIT)      break ;;
  esac
done
rm -f "$fifo"
exit 0
```

---

## API / Interface Changes

Não há API de kernel nova no MVP.

**Superfície userspace nova:**

| Artefato | Tipo | Notas |
|----------|------|-------|
| `bootsplashd` | script/binário | background via `daemon(8)` |
| `bootsplash-client` | script sh | escreve no FIFO |
| `rc.d/bootsplash` | rc script | enable via `sysrc` / `rc.conf.d`; start não-bloqueante |
| Protocolo FIFO | texto linha-a-linha | `HELLO 1` opcional no futuro |
| Temas em `/usr/local/share/...` | dados | PNG exercitados na PR-4 |

**Loader:** sample opcional Fase 0; zero mudança obrigatória em `/boot/loader.conf` principal.

---

## Data Model Changes

Sem banco de dados. Estado efêmero:

- FIFO + pidfile + log sob `/var/run/bootsplash.*` / `/var/log/bootsplash.log`.
- Config em `rc.conf` / `rc.conf.d`.
- Assets de tema em disco (`theme.toml` + PNG).

**Migração:** N/A. Install = copiar arquivos; uninstall = `tools/rollback.sh` + `sysrc bootsplash_enable=NO`.

---

## Alternatives Considered

### 1. Só melhorar o splash in-kernel / PNG animado no vt

- **Ideia:** Esperar ou contribuir GIF/spinner no `vt` (direção Manu/Mateusz).  
- **Prós:** Sem daemon; cedo no boot.  
- **Contras:** Sem progresso `rc`; animação in-kernel é hard; não resolve UX tipo Plymouth.  
- **Decisão:** Complemento opcional da Fase 0; **não** é o MVP.

### 2. Portar Plymouth

- **Prós:** Temas e protocolo maduros.  
- **Contras:** Assumptions Linux/DRM/systemd; esforço grande; sem pacote; risco alto.  
- **Decisão:** Não no MVP.

### 3. Apenas `boot_mute` + orb FreeBSD estático

- **Prós:** Já funciona (`/boot/images/freebsd-logo-rev.png`); baixo risco; branding seguro.  
- **Contras:** Sem progresso dinâmico.  
- **Decisão:** Fase 0 opcional, não solução final.

### 4. Agente vt-texto como **primeiro entregável** (não só fallback)

- **Ideia:** Cortar o produto em Test #1 = FIFO + rc.d + texto na vt; DRM/PNG = Fase 1.1.  
- **Prós:** Testável sem `/dev/fb0`; ignora atomic/DRM master; prova IPC e ordenação rc; alinhado à ausência de fbdev no host.  
- **Contras:** Ainda não é estética Gentoo/Plymouth — isso é consciente e temporário.  
- **Decisão:** **Escolhida como definição do Minimum Viable Test.** DRM permanece meta de Fase 1.1 / PR-4, com vt como fallback permanente.

---

## Security & Privacy Considerations

| Tópico | Análise |
|--------|---------|
| Privilegie | Agente roda como root no boot. MVP vt: só escreve texto e lê FIFO; tema DRM depois — sem interpreter de scripts. |
| FIFO | Permissões `0600 root:wheel`; evita injeção de MSG por user local em multi-user tardio. |
| Path traversal em tema | Validar paths sob o diretório do tema (PR-4). |
| DoS de boot | `start` não-bloqueante; falhas → log + `return 0`; fake-progress com timeout. |
| Segredos | Non-goal GELI. Não logar conteúdo sensível. |
| Supply chain | Só orb FreeBSD oficial / derivadas permitidas; sem marca CloudBSD no tema inicial. |

---

## Observability

- Log: `/var/log/bootsplash.log` e/ou `syslog` facility `daemon` prefixo `bootsplash:`.
- Níveis: `INFO` start/backend; `WARN` reinit DRM (PR-4); `ERR` falha de setup FIFO.
- Contadores em log: `backend=`, duração até `QUIT`, `reinit_count` (DRM).
- Debug: `bootsplash_backend=vt` + enable YES + **`boot_mute` desligado**.

---

## Rollout Plan

Alinhado à **receita BE (A)**:

1. Anotar BE ativa. Criar âncora com nome único `pre-bootsplash-mvp-$(date +%Y%m%d%H%M)` (**não** activate); gravar o nome nas notas do teste.  
2. Instalar arquivos na BE corrente **sem** `bootsplash_enable=YES`.  
3. Smoke do protocolo já logado: FIFO + `fake-progress` + sink/log ou vt dry-run.  
4. Preflight checklist (abaixo) — gate = config do **próximo** boot.  
5. `sysrc bootsplash_enable=YES bootsplash_backend=vt …` na BE corrente (`bootsplash_theme` opcional); reboot **mesma** BE.  
6. Sucesso → documentar; falha → SSH / hard reboot → `bectl activate "$BE_ANCORA" && reboot`.  
7. Feature flag default **NO** nos samples.  
8. Rollback fino: `tools/rollback.sh` (disable + remove drop-ins quiet se houver).

**Não** usar feature flags de kernel; tudo userspace + `sysrc`.

---

## Plano de teste manual #1 (sem trancar a máquina)

> Objetivo: validar **rc.d + FIFO + progresso texto em vt** com recuperação garantida.  
> **Não** valida tema PNG/barra (isso é Test #2 após PR-4).

### Preflight checklist (obrigatório antes do reboot)

**Gate (próximo boot) — abortar Test #1 só se falhar:**

```sh
bectl list
sysrc sshd_enable          # deve ser YES (ou TTY conhecido OK)
service sshd status
ls /boot/loader.conf.d/    # sem bootsplash-quiet / splash-test
# Abortar se algum arquivo ATIVO definir boot_mute=YES para o próximo boot:
rg -n '^[[:space:]]*boot_mute=' /boot/loader.conf /boot/loader.conf.d/* 2>/dev/null
# (comentários em /boot/defaults/loader.conf NÃO contam; só assignments efetivos)
sysrc -a | grep bootsplash || true
pkg search plymouth        # esperado: sem hits (regressão documental)
```

**Informativo (sessão atual — NÃO é gate de abort):**

```sh
kenv boot_mute || true     # pode ser YES por resíduo do boot corrente
kenv splash || true        # descreve ESTE boot apenas; próximo boot segue os arquivos acima
```

Regra: **“sem `boot_mute` nos testes com agente”** = exigência de **config do próximo boot**, não de `kenv` vivo.

### Pré-requisitos

- SSH (`sshd_enable=YES` verificado) ou segundo TTY conhecido.  
- BE âncora criada **antes** de enable (nome único anotado).  
- `bootsplash_backend=vt` apenas.

### Passos

1. `BE_ANCORA="pre-bootsplash-mvp-$(date +%Y%m%d%H%M)"; doas bectl create "$BE_ANCORA"` — **não** ativar; gravar `$BE_ANCORA` e a BE ativa atual nas notas.  
2. Instalar via `tools/install-dropins.sh` (sem `--quiet-png`) na BE **em execução** (tema PR-2 opcional para este gate).  
3. `doas sysrc bootsplash_enable=YES bootsplash_backend=vt bootsplash_fake_progress=YES`  
   (`bootsplash_theme` omitido ou setado — vt ignora assets).  
4. Confirmar que `fake-progress` tem timeout ≤ 30s e termina com `QUIT`.  
5. Repetir preflight **gate** (rg `boot_mute` + drop-ins); se houver `boot_mute=YES` efetivo para o próximo boot → **abortar**, remover a fonte nos arquivos, só então reboot. Não abortar só porque `kenv boot_mute` da sessão atual é YES.  
6. Reboot (permanece na mesma BE ativa).  
7. **Esperado:** linhas de `MSG`/`PROGRESS` na console vt; login/getty alcançável; SSH responde.  
8. Coletar: logs do agente, `dmesg | grep -E 'VT\(|drmfb'`, tempo até login, e **pós-boot** `kenv boot_mute` / `kenv splash` (registro informativo).  
9. Rollback: `doas sysrc bootsplash_enable=NO` **ou** `doas bectl activate "$BE_ANCORA" && reboot`; `tools/rollback.sh`.

### Test #2 (após PR-4) — não parte do MVP gate

- Só se Test #1 passou.  
- `bootsplash_backend=auto` ou `drm` + `bootsplash_theme=freebsd-orb-mvp`; ainda **sem** `boot_mute` efetivo no próximo boot (mesmo gate de arquivos).  
- Esperado: PNG + barra; fallback vt se DRM falhar.

### Critérios de falha / abort

- Sem texto de progresso e sem login/SSH > 60s → hard reboot → `bectl activate "$BE_ANCORA"`.  
- Kernel panic → BE âncora anotada (não debugar “no lugar” sem âncora).

### O que Test #1 **não** cobre

- Renderização de `background.png` / logo / barra.  
- Progresso real de todos os `rc.d`.  
- Handoff Ly/Hyprland / drop de DRM master.  
- Quiet PNG + `boot_mute`.

---

## Key Decisions

1. **Userspace agent, não kernel** — progresso `rc` e temas pedem early userspace; alinhado ao modelo Plymouth e aos limites do splash `vt` atual.  
2. **Repo standalone `freebsd-bootsplash`** — domínio boot/DRM distinto de `desktop-wayland-hypr` e `freebsd-podman-apps`.  
3. **FIFO como IPC do MVP** — simples, testável com `echo`, reversível.  
4. **Test #1 = agente vt-texto como entregável** — não apenas safety net; PNG/barra = Test #2 / PR-4; vt permanece fallback permanente.  
5. **PR-1/PR-3 em `/bin/sh` ou C mínimo** — sem SDL2/libdrm até PR-4.  
6. **`rc.d` não-bloqueante** — `daemon(8)` + pidfile; `fake-progress` em background com timeout + `QUIT`; sem `bootsplash_quit_on=LOGIN` no MVP.  
7. **Receita BE (A)** — `bectl create` âncora **sem** activate; nome único com timestamp (ou rename/destroy se nome fixo existir); install/`sysrc` na BE corrente; rollback pela âncora anotada. `/usr/local` é BE-local.  
8. **Default `bootsplash_enable=NO`** — opt-in; drop-ins only.  
9. **Tema só `theme.toml`** — sem `progress.json` duplicado; backend **vt ignora** tema (não falha se ausente).  
10. **Fase 0 quiet PNG desacoplada** — proibida no Test #1; gate de mute = arquivos do **próximo** boot, não `kenv` da sessão.  
11. **Risco DRM reframed** — com `kld_list`, handoff já ocorreu antes do agente; focar atomic/master/liberação pré-Ly.  
12. **Non-goals explícitos** — protegem o escopo do Minimum Viable Test.  
13. **Protocolo texto estável na v1** — permite trocar implementação do daemon sem refazer emissores.  
14. **Branding FreeBSD orb only** — tema `freebsd-orb-mvp`; assets de `/boot/images` ou derivadas permitidas; sem CloudBSD no tema inicial.  
15. **Integração desktop** — standalone agora; depois pkg/fetch; opt-in em `desktop-wayland-hypr` só na PR-6.  
16. **Shutdown fora do MVP** — sem `rc.shutdown` em Test #1 / PR-0…PR-3; revisitar na Fase 2/3.

---

## Open Questions

1. ~~Linguagem do daemon no MVP~~ → **Resolvido:** sh ou C mínimo para PR-1/PR-3; SDL2/libdrm só PR-4. Preferência sh vs C no PR-3 a cargo do implementador, desde que o contrato vt-texto seja cumprido.  
2. **Momento exato do `BEFORE` no `rcorder` 15.x:** validar no host após existir o script (`rcorder /etc/rc.d/* /usr/local/etc/rc.d/*`); não bloqueia o contrato “start retorna imediato”.  
3. ~~`/var` dataset separado~~ → **Resolvido/fechado neste host:** `/var/run` está em `zroot/ROOT/<BE>`; pós-`FILESYSTEMS` use `/var/run` + `mkdir -p`; `/tmp` só se `/var/run` quebrado.  
4. **Esc no agente DRM:** ler `/dev/console` raw vs VT específica — spike na PR-4.  
5. **Quiet PNG de bridge:** default **não** no Test #1; reavaliar só após Test #2 estável.  
6. ~~Licença/branding PNG~~ → **Resolvido (usuário):** só FreeBSD orb oficial (BSD/trademark-safe); `/boot/images` ou derivadas permitidas; **sem** marca CloudBSD no tema inicial (`freebsd-orb-mvp`).  
7. ~~Integração `desktop-wayland-hypr`~~ → **Resolvido (usuário):** repo standalone **agora**; integração depois via **pkg/fetch**; opt-in no desktop só na **PR-6**.  
8. ~~Shutdown splash~~ → **Resolvido (usuário):** **fora do MVP**; decidir na Fase 2/3. Não incluir `rc.shutdown` no Test #1 nem em PR-0…PR-3.

---

## Risks

| Risco | Severidade | Mitigação |
|-------|------------|-----------|
| Tela preta com `boot_mute` + DRM | Alta | Preflight de **arquivos** do próximo boot (não `kenv` residual); SSH; BE âncora |
| Agente atrasa ou trava `rc` | Alta | `daemon(8)`; start não espera QUIT; fake-progress timeout; enable default NO |
| FIFO/`/var/run` ausente | Baixa neste host | `mkdir -p`; fallback `/tmp` só se necessário |
| Confusão BE create/activate/install | Alta (processo) | Receita A documentada; Test Plan alinhado ao Rollout |
| DRM master preso vs Ly/seatd | Média (pós-MVP) | QUIT libera master; PR-6 |
| Expectativa de “tema gráfico” no Test #1 | Média (produto) | Contrato MVP + fases 1 vs 1.1 explícitas |
| Escopo creep (Plymouth/GELI) | Média | Non-goals + PR Plan |

---

## References

- `splash(4)` FreeBSD — uso vt: `splash=` + `boot_mute="YES"` (commits Manu 2024, D45935 / D45931).  
- Discussão upstream: animação GIF no vt vs Plymouth em userspace ([freebsd-hackers Jul 2024](https://lists.freebsd.org/archives/freebsd-hackers/2024-July/003391.html)); wiki Mateusz *ImproveVtSplashScreenSupport*.  
- Prática local: topic memória `freebsd-boot-splash`; drop-in `cloudbsd-console.conf`; revert de `splash-test.conf`.  
- Host: kernel 15.2-STABLE / userland 15.1-STABLE; `VT(efifb)` 1920×1080 → `drmfb`/`i915`; `kld_list` com `i915kms`; `/usr/local` e `/var/run` em `zroot/ROOT/<BE>`; `sshd_enable=YES`.  
- Projetos vizinhos: `/home/cleber/Documents/DEVEL/desktop-wayland-hypr`, `/home/cleber/Documents/DEVEL/freebsd-podman-apps`.  
- Analogia Linux: busybox `fbsplash` (FIFO + barra); Plymouth — referência de UX/IPC, não de código.

---

## PR Plan

Estratégia: cada PR independentemente revisável/mergeável; o **Test Plan #1** exige **PR-0 + PR-1 + PR-3** (PR-2 recomendado para ter `install-dropins`/tema no tree, soft-dep). Tema PNG **não** entra no critério de sucesso do Test #1.

### PR-0 — Bootstrap do repositório e documentação

- **Título:** `docs: esqueleto do repo freebsd-bootsplash + DESIGN/TEST-PLAN`
- **Arquivos/componentes:** `README.md`, `VERSION`, `LICENSE`, `docs/DESIGN.md`, `docs/TEST-PLAN.md`, árvore `themes/`, `configs/*.sample`, `tests/README-manual.md`
- **Dependências:** nenhuma
- **Descrição:** Repo standalone com este design (incl. receita BE A, MVP Test contract, preflight). Sem daemon ainda.

### PR-1 — Protocolo FIFO + client + smoke sem DRM

- **Título:** `feat: protocolo FIFO, bootsplash-client (sh) e smoke test off-DRM`
- **Arquivos/componentes:** `src/client/`, `tools/fake-progress.sh`, `tests/protocol-smoke.sh`, doc do protocolo
- **Dependências:** PR-0
- **Descrição:** Protocolo texto, cliente sh, sink log-only, `fake-progress` com timeout+`QUIT`. Sem SDL2.

### PR-2 — Tema `freebsd-orb-mvp` + install/rollback

- **Título:** `feat: tema freebsd-orb-mvp (theme.toml → orb /boot/images) e scripts install/rollback`
- **Arquivos/componentes:** `themes/freebsd-orb-mvp/` (`theme.toml` apontando a `/boot/images/freebsd-logo-rev.png` ou correlato; sem `progress.json`; sem assets CloudBSD), `tools/install-dropins.sh`, `tools/rollback.sh`, `configs/*`
- **Dependências:** PR-0 (paralelo a PR-1)
- **Descrição:** Skeleton de tema trademark-safe para PR-4; instalador não ativa serviço. PNGs podem ficar deferred (só paths no TOML) no early PR. **Recomendado** antes do Test #1 para a árvore existir, **não obrigatório** para o gate vt (agente ignora tema).

### PR-3 — `rc.d/bootsplash` + daemon backend `vt` (MVP gate)

- **Título:** `feat: bootsplashd vt-texto + rc.d daemon(8) não-bloqueante`
- **Arquivos/componentes:** `src/bootsplashd/` (sh ou C mínimo), `rc.d/bootsplash`, sample `rc.conf.d`
- **Dependências:** PR-1 (**PR-2 opcional/soft** — tema não é requisito de runtime do backend vt)
- **Descrição:** Cumpre o **MVP Test contract**: background start, fake-progress, texto na console, enable default NO; tema ausente não derruba o daemon em `vt`. Destrava Test Plan #1.

### PR-4 — Backend DRM/KMS + Test #2

- **Título:** `feat: backend DRM/KMS com reinit, drop master e fallback vt`
- **Arquivos/componentes:** `src/bootsplashd/` (libdrm ou SDL2 KMSDRM), docs Test #2
- **Dependências:** PR-3
- **Descrição:** Blit PNG+barra; reinit/fallback; sem `boot_mute` no primeiro teste DRM. Aqui entra stack gráfico.

### PR-5 — Progresso `rc` real (emissores mínimos)

- **Título:** `feat: emissores de progresso rc (Fase 2)`
- **Arquivos/componentes:** `rc.d/bootsplash_m_{net,dbus,seatd,done}`; `tools/bootsplash-emit.sh`; `tools/bootsplash-rc-watchdog.sh`; `bootsplash_rc_progress` + path `fake_progress=NO`
- **Dependências:** PR-3 (idealmente PR-4)
- **Descrição:** Instrumentação reversível para poucos serviços (NETWORKING, dbus, seatd) + `QUIT` explícito em `bootsplash_m_done` (`BEFORE: LOGIN`). Sem wrappers nos `rc.d` de terceiros.

### PR-6a — Handoff limpo pré-Ly

- **Título:** `feat: quit limpo pré-Ly (DRM handoff)`
- **Arquivos/componentes:** teardown DRM (frame preto + `SDL_Quit`); `tools/bootsplash-quit.sh`; sync curto em `bootsplash_m_done` antes de `LOGIN`
- **Dependências:** PR-4, PR-5
- **Descrição:** Reduz corrida com getty Ly (`ttyv1`). Sem shutdown splash. **Opt-in `desktop-wayland-hypr` adiado (PR-6b).**

### PR-6b — Opt-in desktop

- **Título:** `feat: opt-in freebsd-bootsplash em desktop-wayland-hypr`
- **Arquivos/componentes:** flag `--bootsplash` no `install.sh` do desktop (SDL2 + `install-dropins.sh` via sibling/`BOOTSPLASH_SRC`/clone); enable continua default NO
- **Dependências:** PR-6a
- **PR desktop:** https://github.com/cleberalves40/desktop-wayland-hypr/pull/1 (VERSION 0.4.0)

### PR-7 — Tema DRM + MSG + fade

- **Título:** `feat: theme.toml + on-screen MSG + fade-out (DRM)`
- **Arquivos/componentes:** parse `theme.toml` no `bootsplashd-drm`; `SDL2_ttf` + DejaVu; fade ~500 ms no handoff; `--dump-theme` smoke
- **Dependências:** PR-4+
- **Descrição:** Aproxima UX estilo Plymouth no agente nativo (ver `PLYMOUTH-PORT-SPIKE.md`).
- **Status:** merged; Test #5 PASS (0.7.1 quote-strip).

### PR-8 — Marcos early + port overlay

- **Título:** `feat: marcos fs/devd + port sysutils/freebsd-bootsplash`
- **Arquivos/componentes:** `rc.d/bootsplash_m_{fs,devd}`; escada 20/30; install/rollback/smoke; docs Test #5/#6; port no `freebsd-ports-overlay`
- **Dependências:** PR-5+
- **Descrição:** Preenche o início da barra (FILESYSTEMS → devd) antes de NETWORKING; empacota no overlay poudriere. GELI continua fora.

### PR-9 — Spike shutdown splash (L1)

- **Título:** `spike: shutdown splash vt opt-in (L1)`
- **Arquivos/componentes:** `docs/SHUTDOWN-SPIKE.md`; `tools/bootsplash-shutdown.sh`; `rc.d/bootsplash_shutdown` (`KEYWORD: shutdown`); sample `bootsplash_shutdown=NO`
- **Dependências:** PR-3+
- **Descrição:** Camada L0 = loader `shutdown_splash` (Fase 0). L1 = vt userspace no `rc.shutdown` (protótipo). L2 DRM adiado. Default OFF.

---

*Fim do design draft rev. 4 — MVP FreeBSD bootsplash testável.*
