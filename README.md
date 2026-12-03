# freebsd-bootsplash

Agente userspace leve de bootsplash para FreeBSD (UEFI + `vt`), no espírito de um Plymouth minimalista: progresso via FIFO após `mountroot`, com primeiro entregável em **texto na vt** e backend DRM/PNG depois.

**Status:** `bootsplashd` vt-texto + `rc.d` (PR-3). Default **`bootsplash_enable=NO`**. Só habilite após o preflight do Test #1.

| | |
|---|---|
| Versão | ver `VERSION` |
| Licença | BSD-2-Clause (`LICENSE`) |
| Design | [`docs/DESIGN.md`](docs/DESIGN.md) |
| Protocolo | [`docs/PROTOCOL.md`](docs/PROTOCOL.md) |
| Teste manual | [`docs/TEST-PLAN.md`](docs/TEST-PLAN.md) |

## O que este projeto é

- **MVP Test #1:** `rc.d` + FIFO + linhas `MSG`/`PROGRESS` na console vt, com BE âncora e rollback.
- **Depois:** backend DRM/KMS (tema `freebsd-orb-mvp`), progresso `rc` real, handoff limpo antes do DM.

## Smoke (sem reboot)

```sh
./tests/protocol-smoke.sh
./tests/install-rollback-smoke.sh
./tests/bootsplashd-vt-smoke.sh
```

## Install (continua desabilitado)

```sh
doas ./tools/install-dropins.sh   # inclui rc.d + bootsplashd; enable=NO
doas ./tools/rollback.sh
```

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
src/bootsplashd/ bootsplashd (vt-texto)
rc.d/           bootsplash (daemon(8), não-bloqueante)
tools/          fake-progress, fifo-log-sink, install, rollback
tests/          smokes + guia manual
```

## Roadmap de PRs

1. **PR-0…PR-2:** docs, protocolo, tema/install — merged.
2. **PR-3** (atual): `bootsplashd` vt + `rc.d` — **gate do Test #1**.
3. **PR-4+:** DRM, progresso real, handoff DM.

## Host de referência

Laptop FreeBSD amd64 UEFI, `kern.vty=vt`, Intel i915 (`efifb` → `drmfb`), ZFS + `bectl`.
