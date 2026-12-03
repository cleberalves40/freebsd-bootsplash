# freebsd-bootsplash

Agente userspace leve de bootsplash para FreeBSD (UEFI + `vt`), no espírito de um Plymouth minimalista: progresso via FIFO após `mountroot`, com primeiro entregável em **texto na vt** e backend DRM/PNG depois.

**Status:** 0.8.3 — Test #1–#6 PASS; shutdown splash spike L1 (opt-in, default NO). Default enable=NO.

| | |
|---|---|
| Versão | ver `VERSION` |
| Licença | BSD-2-Clause (`LICENSE`) |
| Design | [`docs/DESIGN.md`](docs/DESIGN.md) |
| Protocolo | [`docs/PROTOCOL.md`](docs/PROTOCOL.md) |
| Teste manual | [`docs/TEST-PLAN.md`](docs/TEST-PLAN.md) |
| Plymouth? | [`docs/PLYMOUTH-PORT-SPIKE.md`](docs/PLYMOUTH-PORT-SPIKE.md) — por que não portar; caminho nativo |

## O que este projeto é

- **MVP Test #1:** `rc.d` + FIFO + linhas `MSG`/`PROGRESS` na console vt, com BE âncora e rollback.
- **Depois:** backend DRM/KMS (tema `freebsd-orb-mvp`), progresso `rc` real, handoff limpo antes do DM.

## Smoke (sem reboot)

```sh
./tests/protocol-smoke.sh
./tests/install-rollback-smoke.sh
./tests/bootsplashd-vt-smoke.sh
./tests/drm-build-smoke.sh
./tests/rc-progress-smoke.sh
./tests/handoff-smoke.sh
./tests/theme-parse-smoke.sh
./tests/client-timeout-smoke.sh
./tests/shutdown-spike-smoke.sh
```

Shutdown (opt-in): ver [`docs/SHUTDOWN-SPIKE.md`](docs/SHUTDOWN-SPIKE.md) — `bootsplash_shutdown=YES` (default NO).

## Install (continua desabilitado)

```sh
doas ./tools/install-dropins.sh   # inclui rc.d + bootsplashd; enable=NO
doas ./tools/rollback.sh
```

Pacote overlay: [`sysutils/freebsd-bootsplash`](https://github.com/cleberalves40/freebsd-ports-overlay/tree/main/sysutils/freebsd-bootsplash) (poudriere `-O overlay`).

### Test #1 (reboot) — só depois do preflight

```sh
# 1) BE âncora (NÃO activate)
BE_ANCORA="pre-bootsplash-mvp-$(date +%Y%m%d%H%M)"
doas bectl create "$BE_ANCORA"

# 2) Install na BE corrente
doas ./tools/install-dropins.sh   # sem --quiet-png

# 3) Preflight gate (abortar se boot_mute efetivo no próximo boot)
rg -n '^[[:space:]]*boot_mute=' /boot/loader.conf /boot/loader.conf.d/* 2>/dev/null

# 4) Enable + reboot (mesma BE)
doas sysrc bootsplash_enable=YES bootsplash_backend=vt bootsplash_fake_progress=YES
# reboot
```

Rollback: `doas sysrc bootsplash_enable=NO` ou `doas bectl activate "$BE_ANCORA" && reboot`.

## Árvore

```text
docs/           DESIGN + TEST-PLAN + PROTOCOL
configs/        samples (enable NO)
themes/         freebsd-orb-mvp (metadata → /boot/images)
src/client/     bootsplash-client
src/bootsplashd/ bootsplashd (vt + DRM)
rc.d/           bootsplash + bootsplash_m_* (marcos PR-5/PR-8)
tools/          fake-progress, emit, watchdog, install, rollback
tests/          smokes + guia manual
```

## Roadmap de PRs

1. **PR-0…PR-6b:** MVP + handoff + opt-in desktop — merged (Test #1–#4).
2. **PR-7:** `theme.toml` + MSG + fade — Test #5 PASS (0.7.x; quote-strip 0.7.1).
3. **PR-8** (atual): marcos `bootsplash_m_{fs,devd}` (20/30) + docs; port `sysutils/freebsd-bootsplash` no overlay.

```sh
# no checkout do desktop:
doas sh ./install.sh --user YOU --bootsplash --dry-run
doas sh ./install.sh --user YOU --bootsplash
```

## Host de referência

Laptop FreeBSD amd64 UEFI, `kern.vty=vt`, Intel i915 (`efifb` → `drmfb`), ZFS + `bectl`.
