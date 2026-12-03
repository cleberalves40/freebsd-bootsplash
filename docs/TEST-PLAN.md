# Test Plan — freebsd-bootsplash

Fonte canônica do contrato e dos passos: também em [`DESIGN.md`](DESIGN.md) (seções *MVP Test contract* e *Plano de teste manual #1*). Este arquivo é o checklist operacional.

## Escopo

| Teste | Quando | O que prova | O que não prova |
|-------|--------|-------------|-----------------|
| **#1 (MVP gate)** | Após **PR-0 + PR-1 + PR-3** (PR-2 opcional) | `rc.d` + FIFO + texto vt; rollback BE | PNG, barra, DRM, progresso rc real |
| **#2** | Após **PR-4** | Tema orb + barra DRM; fallback vt | GELI, handoff Ly polido |

**PR-0 sozinha não habilita reboot de teste** — não há daemon.

---

## Test #1 — contrato

| Item | Valor |
|------|--------|
| Inputs | `bootsplash_enable=YES`, `bootsplash_backend=vt`, FIFO `/var/run/bootsplash.fifo`; tema **opcional** (vt ignora) |
| Processos | `daemon(8)` + pidfile; `fake-progress` em background, timeout ≤ 30s, termina em `QUIT` |
| UX | Só texto `MSG` / `PROGRESS` em `/dev/console` (ou ttyv ativa) |
| Boot | Start **não** bloqueia `LOGIN`/getty |
| Rollback | `sysrc bootsplash_enable=NO` **ou** `bectl activate "$BE_ANCORA" && reboot` |

---

## Preflight (gate do próximo boot)

Abortar o Test #1 **somente** se o gate falhar:

```sh
bectl list
sysrc sshd_enable          # YES, ou TTY conhecido OK
service sshd status
ls /boot/loader.conf.d/    # sem bootsplash-quiet / splash-test ativos
rg -n '^[[:space:]]*boot_mute=' /boot/loader.conf /boot/loader.conf.d/* 2>/dev/null
# Só assignments efetivos contam (não comentários em defaults)
sysrc -a | grep bootsplash || true
```

Informativo (sessão atual — **não** é gate):

```sh
kenv boot_mute || true
kenv splash || true
```

Regra: sem `boot_mute=YES` **nos arquivos do próximo boot** ao testar o agente.

---

## Receita BE A (obrigatória)

`/usr/local` neste host é **BE-local** (`zroot/ROOT/<BE>`).

```sh
# 1. Anotar BE ativa
bectl list

# 2. Âncora com nome único — NÃO activate
BE_ANCORA="pre-bootsplash-mvp-$(date +%Y%m%d%H%M)"
doas bectl create "$BE_ANCORA"
# gravar $BE_ANCORA e a BE ativa nas notas do teste

# 3. Instalar / sysrc na BE AINDA em execução
#    (tools/install-dropins.sh — a partir da PR-2/PR-3)

# 4. Reboot na MESMA BE (já ativa)

# 5. Rollback se necessário
doas bectl activate "$BE_ANCORA" && reboot
```

---

## Passos Test #1 (quando PR-3 existir)

1. Criar BE âncora (acima).
2. Instalar drop-ins **sem** `--quiet-png` / sem ativar quiet loader.
3. `doas sysrc bootsplash_enable=YES bootsplash_backend=vt bootsplash_fake_progress=YES`
4. Confirmar timeout do fake-progress ≤ 30s e `QUIT` final.
5. Repetir preflight **gate**; se `boot_mute=YES` efetivo → abortar e limpar arquivos.
6. Reboot (mesma BE).
7. Esperado: linhas na vt; login/getty; SSH responde.
8. Coletar logs do agente, `dmesg | grep -E 'VT\(|drmfb'`, tempo até login; pós-boot `kenv` só informativo.
9. Rollback: disable ou activate âncora; `tools/rollback.sh` quando existir.

### Falha / abort

- Sem progresso e sem login/SSH > 60s → hard reboot → `bectl activate "$BE_ANCORA"`.
- Panic → usar âncora anotada; não debugar “no lugar” sem âncora.

---

## Test #2 (após PR-4) — rascunho

- Só se Test #1 passou.
- `bootsplash_backend=auto` ou `drm` + `bootsplash_theme=freebsd-orb-mvp`.
- Mesmo gate: sem `boot_mute` efetivo no próximo boot.
- Esperado: PNG + barra; fallback vt se DRM falhar.

---

## PR-0 — verificação do esqueleto

Sem reboot. Checklist de esqueleto (já merged):

- [x] `README.md`, `LICENSE`, `VERSION` presentes
- [x] `docs/DESIGN.md` e `docs/TEST-PLAN.md` presentes
- [x] `configs/*.sample` com `bootsplash_enable=NO`
- [x] `themes/freebsd-orb-mvp/theme.toml` aponta orb do sistema (sem redistribuir logo)
- [x] `tests/README-manual.md` aponta para este plano
- [x] Diretórios placeholder `src/`, `rc.d/`, `tools/` existem (sem daemon)

## PR-1 — verificação do protocolo (off-DRM)

Sem reboot:

```sh
./tests/protocol-smoke.sh
```

Esperado: `PASS: protocol-smoke (...)`.

- [x] `docs/PROTOCOL.md` presente
- [x] `src/client/bootsplash-client` executável
- [x] `tools/fifo-log-sink.sh` e `tools/fake-progress.sh` executáveis
- [x] Smoke passa no host (`./tests/protocol-smoke.sh`)

## PR-2 — tema + install/rollback

Sem reboot / sem enable:

```sh
./tests/install-rollback-smoke.sh
```

- [x] `themes/freebsd-orb-mvp/theme.toml` → `/boot/images/freebsd-logo-rev.png`
- [x] `tools/install-dropins.sh` instala com `bootsplash_enable=NO`
- [x] Sem `--quiet-png` por padrão (incompatível com Test #1)
- [x] `tools/rollback.sh` remove via manifest (+ `sysrc` no sistema vivo)
- [x] Smoke DESTDIR passa

## PR-3 — bootsplashd vt + rc.d (MVP gate)

Sem reboot obrigatório para o smoke:

```sh
./tests/bootsplashd-vt-smoke.sh
```

- [x] `src/bootsplashd/bootsplashd` (vt-texto; tema ausente não derruba)
- [x] `rc.d/bootsplash` — `REQUIRE: FILESYSTEMS`, `BEFORE: LOGIN`, start não-bloqueante via `daemon(8)`, fake-progress opcional, enable default NO
- [x] `install-dropins.sh` instala daemon + rc.d
- [x] Smokes: protocol, install-rollback, bootsplashd-vt

Reboot Test #1: seguir passos deste TEST-PLAN (BE âncora + preflight + enable).

## Test #1 verdict (host laptop)

| Critério | Resultado |
|----------|-----------|
| Serviço / FIFO / paint log | **PASS** |
| Visível no Alt+F1 / útil no boot | **FAIL** |
| Ly (ttyv1) | Não tocar (regressão corrigida) |

Conclusão: backend **vt** permanece como fallback; UX gráfica = **Test #2 / DRM**.

## PR-4 — DRM build smoke

```sh
./tests/drm-build-smoke.sh
```

## Test #2 (manual, após merge PR-4)

Preflight (igual Test #1) **sem** `boot_mute`. BE âncora.

```sh
doas ./tools/install-dropins.sh
doas sysrc -f /usr/local/etc/rc.conf.d/bootsplash \
  bootsplash_enable=YES bootsplash_backend=drm \
  bootsplash_theme=freebsd-orb-mvp bootsplash_fake_progress=YES
# reboot — orb + barra no framebuffer; QUIT libera DRM
# fallback: bootsplash_backend=auto
```

Rollback: `bootsplash_enable=NO` ou BE âncora.

## Retest — barra de progresso suave (0.4.1)

Após Test #2 (orb + barra visíveis), o preenchimento saltava em degraus e “flickerava”.
O DRM interpola `PROGRESS` a ~60 fps (cena em cache + lerp exponencial + vsync).

```sh
# já instalado com backend=drm; só precisa do binário 0.4.1+
# reboot — a barra deve preencher de forma contínua, sem saltos bruscos
```

Critério visual: fill contínuo entre os marcos do fake-progress; saída ainda libera DRM.

## PR-5 — progresso rc real (smoke)

```sh
./tests/rc-progress-smoke.sh
./tests/install-rollback-smoke.sh
```

## Test #3 (manual, após PR-5)

BE âncora. Manter `backend=drm`. Trocar a fonte do progresso:

```sh
doas ./tools/install-dropins.sh   # preserva rc.conf.d existente
doas sysrc -f /usr/local/etc/rc.conf.d/bootsplash \
  bootsplash_fake_progress=NO bootsplash_rc_progress=YES
# reboot — marcos reais (NETWORKING/dbus/seatd) + QUIT antes de LOGIN
```

Critério: barra avança nos marcos reais (timing ≠ passos fixos de 2s do fake); orb ok; DRM liberado antes do Ly.
Rollback: `bootsplash_rc_progress=NO` + `bootsplash_fake_progress=YES`, ou BE âncora.

## PR-6a — handoff pré-Ly (smoke)

```sh
./tests/handoff-smoke.sh
./tests/drm-build-smoke.sh
```

## Test #4 (manual, após PR-6a)

Mesmo enable que Test #3 (`backend=drm`, `rc_progress=YES`, `fake=NO`).

```sh
doas ./tools/install-dropins.sh   # preserva rc.conf.d
# reboot — após marcos, frame preto + SDL_Quit antes do getty Ly (ttyv1)
```

Critério:
- Log com `RX QUIT` e `drm_released=1`
- Ly sobe sem disputa óbvia de DRM / freeze na última frame do splash
- Opcional: Esc durante o splash → saída `VERBOSE`

## PR-7 — tema + MSG + fade (smoke)

```sh
./tests/theme-parse-smoke.sh
./tests/drm-build-smoke.sh
```

Deps: `sdl2_ttf`, fonte DejaVu (`dejavu`).

## Test #5 (manual, após PR-7)

Mesmo enable que Test #3/#4 (`backend=drm`, `theme=freebsd-orb-mvp`, `rc_progress=YES`).

```sh
doas ./tools/install-dropins.sh
doas pkg install -y sdl2_ttf dejavu   # se ainda não instalados
# reboot — MSG dos marcos visível; fade ~500ms antes do Ly
```

Critério: texto MSG na splash; cores/geometria do `theme.toml`; log com `fade_ms=` e `drm_released=1`.

### Test #5 verdict (host laptop)

- **PASS** (2026-12-03): orb + barra + MSG + fade visual; log `msg=1` `fade_ms=500` `drm_released=1`.
- 0.7.0 bar-only por aspas no path do `theme.toml` (`fgets` `\n`); corrigido em **0.7.1** (PR #13).
- Reboot de validação 0.7.1: `image=/boot/images/freebsd-logo-rev.png` sem aspas, sem `WARN IMG_Load`.

## Fase 0 — quiet PNG no loader (manual, desacoplado do agente)

**Incompatível com o agente DRM no mesmo boot** (`boot_mute` + DRM = risco de tela preta). Testar isolado.

```sh
BE_ANCORA="pre-bootsplash-fase0-quiet-$(date +%Y%m%d%H%M)"
doas bectl create "$BE_ANCORA"
doas cp -a /usr/local/etc/rc.conf.d/bootsplash /usr/local/etc/rc.conf.d/bootsplash.bak-pre-fase0
doas sysrc -f /usr/local/etc/rc.conf.d/bootsplash bootsplash_enable=NO
doas tee /boot/loader.conf.d/bootsplash-quiet.conf <<'EOF'
boot_mute="YES"
splash="/boot/images/freebsd-logo-rev.png"
shutdown_splash="/boot/images/freebsd-logo-rev.png"
EOF
# reboot — orb quiet no loader; no poweroff, shutdown_splash
```

Critério: logo PNG no boot (mute); no shutdown/reboot seguinte, `shutdown_splash` no desligar.

Reverter (obrigatório antes de voltar ao agente):

```sh
doas rm -f /boot/loader.conf.d/bootsplash-quiet.conf
doas sysrc -f /usr/local/etc/rc.conf.d/bootsplash bootsplash_enable=YES
# ou restaurar: doas cp -a .../bootsplash.bak-pre-fase0 .../bootsplash
# reboot
```

Emergência: `doas bectl activate "$BE_ANCORA" && reboot`.

## PR-8 — marcos fs/devd (smoke)

```sh
./tests/rc-progress-smoke.sh
./tests/install-rollback-smoke.sh
```

Escada: fs 20 → devd 30 → net 40 → dbus 60 → seatd 80 → done 100.

## Test #6 (manual, após PR-8)

Mesmo enable que Test #5. Critério: MSG `filesystems ready` / `devd ready` no splash e no log antes de networking.

### Test #6 verdict (host laptop)

- **FAIL** (2026-12-03, 0.8.0): boot congelou; CTRL+C para continuar. Causa: `bootsplash_m_fs` (BEFORE NETWORKING) escrevia o FIFO sem reader (DRM ainda em `SDL_Init`) → write bloqueava o `rc`.
- **0.8.1:** client com timeout de escrita + tentativa de abrir FIFO antes do SDL. Reboot seguinte: **sem splash e sem linhas novas no log** (agente sumiu). FIFO-before-SDL revertido.
- **Fix 0.8.2:** client timeout mantido; emit com retries curtos; `m_fs` sem `BEFORE NETWORKING`; `m_net`/`m_done` sem REQUIRE hard de fs/devd; breadcrumbs no `rc.d` + dispatcher. Marcos fs/devd opcionais.
- **PASS** (2026-12-03, 0.8.2): splash visível; log `rc start begin` → DRM window → fs 20 → devd 30 → net/dbus/seatd → fade `drm_released=1`.
