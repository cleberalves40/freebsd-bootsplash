# Testes manuais

Plano completo: [`../docs/TEST-PLAN.md`](../docs/TEST-PLAN.md).

## Estado atual (PR-0)

Não há `protocol-smoke.sh` nem daemon. Validação desta entrega = checklist “PR-0 — verificação” no TEST-PLAN (arquivos e samples).

## Depois da PR-1

- `tests/protocol-smoke.sh` — FIFO + client + sink log, sem DRM e sem reboot.

## Depois da PR-3

- Seguir Test #1 no TEST-PLAN (BE âncora, preflight, reboot, rollback).
