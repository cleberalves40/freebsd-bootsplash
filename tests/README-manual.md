# Testes manuais

Plano completo: [`../docs/TEST-PLAN.md`](../docs/TEST-PLAN.md).

## Estado atual (PR-1)

```sh
./tests/protocol-smoke.sh
```

FIFO + `bootsplash-client` + `fake-progress` + sink log-only. Sem DRM, sem reboot, sem `rc.d`.

Ainda **não** há `bootsplashd` — Test #1 de boot só após a PR-3.

## Depois da PR-3

- Seguir Test #1 no TEST-PLAN (BE âncora, preflight, reboot, rollback).
