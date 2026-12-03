# Spike — shutdown splash

**Status:** spike (0.8.3). Default **OFF** (`bootsplash_shutdown=NO`).  
**Decisão de produto:** pendente — este documento + o protótipo `rc.d/bootsplash_shutdown` existem para avaliar, não para ligar no host sem teste explícito.

## Camadas possíveis

| Camada | Mecanismo | Esforço | UX | Risco neste laptop |
|--------|-----------|---------|----|--------------------|
| **L0 – Loader** | `shutdown_splash="/boot/images/….png"` em `loader.conf.d` | Zero (stock) | PNG estático no poweroff | Baixo; já coberto na Fase 0 (com `boot_mute`, isolado do agente) |
| **L1 – VT userspace** | `KEYWORD: shutdown` + `bootsplashd -b vt` | Baixo (protótipo) | Texto/MSG na console durante `rc.shutdown` | Baixo; não disputa KMS com Hyprland/Ly |
| **L2 – DRM userspace** | Reabrir KMSDRM depois do DM | Alto | Orb+barra como no boot | Alto: Ly/seatd/Hyprland ainda podem segurar o master; timing frágil |

Plymouth no Linux combina L0-ish (initramfs) + units de shutdown. No FreeBSD não há ramfs de shutdown equivalente; L1/L2 vivem só no `rc.shutdown`.

## Achados do spike

1. O agente de **boot** (`rc.d/bootsplash`) tem `stop_cmd` mas **não** tem `KEYWORD: shutdown` — no poweroff o stop atual quase não roda via `rcorder -k shutdown`.
2. Serviços gráficos locais (`seatd`) *têm* `KEYWORD: shutdown`. Um splash DRM cedo demais no shutdown compete com eles.
3. **L0** basta para “logo no desligar” sem código novo. **L1** aproxima a UX do boot (MSG) com segurança. **L2** só vale depois de coordenar parada do DM (Ly) e validar em BE âncora.

## Protótipo (L1)

- `rc.d/bootsplash_shutdown` — `KEYWORD: shutdown`; `stop` dispara o splash; `start` é no-op.
- `tools/bootsplash-shutdown.sh` — sobe `bootsplashd` em **vt** (default), MSG “Shutting down…”, hold curto, `QUIT`.
- Gates: `bootsplash_enable=YES` **e** `bootsplash_shutdown=YES` (default NO).
- Opcional: `bootsplash_shutdown_backend=vt|drm|auto` (spike recomenda **vt**).

## Como testar (manual)

```sh
# BE âncora
doas bectl create "pre-bootsplash-shutdown-$(date +%Y%m%d%H%M)"

doas sysrc -f /usr/local/etc/rc.conf.d/bootsplash bootsplash_shutdown=YES
# reboot ou shutdown — durante o poweroff, console vt com MSG
# Reverter:
doas sysrc -f /usr/local/etc/rc.conf.d/bootsplash bootsplash_shutdown=NO
```

Critério L1: mensagem/progresso visível na vt durante o desligar; boot normal (DRM) inalterado.

## Recomendação

1. **Curto prazo:** oferecer L0 documentado (Fase 0 / `--quiet-png` só no experimento) para quem quiser PNG stock no shutdown **sem** agente.
2. **Produto:** aceitar L1 como opt-in (`bootsplash_shutdown=YES`) se o teste manual passar.
3. **Adiar L2** até haver handoff explícito “pare Ly/seatd → reclame DRM → splash → halt”.

GELI gráfico continua **fora** (este host: `zroot` sem encryption; ver DESIGN non-goals).
