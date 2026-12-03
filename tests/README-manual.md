# Testes manuais

Plano completo: [`../docs/TEST-PLAN.md`](../docs/TEST-PLAN.md).

## Estado atual (PR-3)

```sh
./tests/protocol-smoke.sh
./tests/install-rollback-smoke.sh
./tests/bootsplashd-vt-smoke.sh
```

Daemon vt-texto + `rc.d` existem; default `bootsplash_enable=NO`.

Para o **Test #1 com reboot**, seguir o TEST-PLAN (BE âncora, preflight sem `boot_mute`, `sysrc` enable, rollback).
