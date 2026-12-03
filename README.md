# freebsd-bootsplash

Agente userspace leve de bootsplash para FreeBSD (UEFI + `vt`), no espírito de um Plymouth minimalista: progresso via FIFO após `mountroot`, com primeiro entregável em **texto na vt** e backend DRM/PNG depois.

**Status:** tema + install/rollback (PR-2). Ainda **não** há `bootsplashd`/`rc.d` de boot. Install deixa `bootsplash_enable=NO`.

| | |
|---|---|
| Versão | ver `VERSION` |
| Licença | BSD-2-Clause (`LICENSE`) |
| Design | [`docs/DESIGN.md`](docs/DESIGN.md) |
| Protocolo | [`docs/PROTOCOL.md`](docs/PROTOCOL.md) |
| Teste manual | [`docs/TEST-PLAN.md`](docs/TEST-PLAN.md) |

## O que este projeto é

- **MVP Test #1 (planejado):** `rc.d` + FIFO + linhas `MSG`/`PROGRESS` na console vt, com BE âncora e rollback.
- **Depois:** tema `freebsd-orb-mvp` (orb FreeBSD em `/boot/images`), backend DRM/KMS, progresso `rc` real, handoff limpo antes do DM.

## O que este projeto não é

- Plymouth portado / temas Plymouth.
- Splash in-kernel GIF.
- Prompt gráfico GELI.
- Substituição obrigatória do splash `boot_mute` + PNG do loader (Fase 0 opcional e desacoplada do Test #1).

## Smoke (sem reboot)

```sh
./tests/protocol-smoke.sh
./tests/install-rollback-smoke.sh
```

Protocolo FIFO + install/rollback em `DESTDIR` (não mexe no sistema vivo). Ver `docs/PROTOCOL.md`.

## Install (ainda desabilitado)

```sh
doas ./tools/install-dropins.sh          # tema + client + rc.conf.d com enable=NO
doas ./tools/rollback.sh                 # remove artefatos + force enable=NO
# NÃO use --quiet-png no Test #1 (preflight aborta se boot_mute ativo)
```

## Árvore

```text
docs/           DESIGN + TEST-PLAN + PROTOCOL
configs/        samples rc.conf.d / loader.conf.d (opt-in, default OFF)
themes/         freebsd-orb-mvp (metadata; PNG via path do sistema)
src/client/     bootsplash-client (sh)
src/bootsplashd/  (PR-3)
rc.d/           script rc (PR-3)
tools/          fifo-log-sink, fake-progress, install-dropins, rollback
tests/          protocol-smoke, install-rollback-smoke + guia manual
```

## Roadmap de PRs

1. **PR-0:** docs + esqueleto — merged.
2. **PR-1:** protocolo FIFO + client sh + smoke off-DRM — merged.
3. **PR-2** (atual): tema `freebsd-orb-mvp` + install/rollback.
4. **PR-3:** `bootsplashd` vt-texto + `rc.d` não-bloqueante — **gate do Test #1**.
5. **PR-4+:** DRM, progresso real, handoff DM.

Detalhes e contrato do Test #1: `docs/DESIGN.md`.

## Segurança do primeiro teste (quando existir código)

- Default: `bootsplash_enable=NO`.
- Receita BE A: `bectl create` âncora **sem** activate; install na BE corrente; rollback pela âncora.
- Preflight: **não** ter `boot_mute=YES` efetivo nos arquivos do **próximo** boot ao testar o agente.
- SSH ou TTY conhecido antes do reboot.

Pode instalar drop-ins (enable permanece `NO`). Só faça `sysrc bootsplash_enable=YES` após a PR-3 e o preflight do TEST-PLAN.

## Host de referência

Laptop FreeBSD amd64 UEFI, `kern.vty=vt`, Intel i915 (`efifb` → `drmfb`), ZFS + `bectl`. Ver design para versões kernel/userland.
