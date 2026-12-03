# freebsd-bootsplash

Agente userspace leve de bootsplash para FreeBSD (UEFI + `vt`), no espírito de um Plymouth minimalista: progresso via FIFO após `mountroot`, com primeiro entregável em **texto na vt** e backend DRM/PNG depois.

**Status:** esqueleto (PR-0). Ainda **não** há daemon nem `rc.d` instalável. Não ative nada em produção a partir deste commit.

| | |
|---|---|
| Versão | ver `VERSION` |
| Licença | BSD-2-Clause (`LICENSE`) |
| Design | [`docs/DESIGN.md`](docs/DESIGN.md) |
| Teste manual | [`docs/TEST-PLAN.md`](docs/TEST-PLAN.md) |

## O que este projeto é

- **MVP Test #1 (planejado):** `rc.d` + FIFO + linhas `MSG`/`PROGRESS` na console vt, com BE âncora e rollback.
- **Depois:** tema `freebsd-orb-mvp` (orb FreeBSD em `/boot/images`), backend DRM/KMS, progresso `rc` real, handoff limpo antes do DM.

## O que este projeto não é

- Plymouth portado / temas Plymouth.
- Splash in-kernel GIF.
- Prompt gráfico GELI.
- Substituição obrigatória do splash `boot_mute` + PNG do loader (Fase 0 opcional e desacoplada do Test #1).

## Árvore

```text
docs/           DESIGN + TEST-PLAN
configs/        samples rc.conf.d / loader.conf.d (opt-in, default OFF)
themes/         freebsd-orb-mvp (metadata; PNG via path do sistema)
src/            bootsplashd + client (PRs seguintes)
rc.d/           script rc (PR-3)
tools/          fake-progress, install, rollback (PRs seguintes)
tests/          smoke + guia manual
```

## Roadmap de PRs

1. **PR-0** (esta): docs + esqueleto — sem daemon.
2. **PR-1:** protocolo FIFO + client sh + smoke off-DRM.
3. **PR-2:** tema `freebsd-orb-mvp` + install/rollback (soft-dep do Test #1).
4. **PR-3:** `bootsplashd` vt-texto + `rc.d` não-bloqueante — **gate do Test #1**.
5. **PR-4+:** DRM, progresso real, handoff DM.

Detalhes e contrato do Test #1: `docs/DESIGN.md`.

## Segurança do primeiro teste (quando existir código)

- Default: `bootsplash_enable=NO`.
- Receita BE A: `bectl create` âncora **sem** activate; install na BE corrente; rollback pela âncora.
- Preflight: **não** ter `boot_mute=YES` efetivo nos arquivos do **próximo** boot ao testar o agente.
- SSH ou TTY conhecido antes do reboot.

Não rode install/enable até a PR-3 existir e o TEST-PLAN ser seguido.

## Host de referência

Laptop FreeBSD amd64 UEFI, `kern.vty=vt`, Intel i915 (`efifb` → `drmfb`), ZFS + `bectl`. Ver design para versões kernel/userland.
