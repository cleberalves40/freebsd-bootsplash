# Tema `freebsd-orb-mvp`

Metadados em `theme.toml`. O PNG do orb **não** é copiado para este repositório: usa-se o path do sistema `/boot/images/freebsd-logo-rev.png` (FreeBSD base).

Instalação (PR-2):

```sh
doas ./tools/install-dropins.sh
# → /usr/local/share/freebsd-bootsplash/themes/freebsd-orb-mvp/
```

- **Test #1 (vt):** o agente ignora este tema.
- **Test #2 (DRM):** lê `theme.toml` e faz blit do orb + barra.

Sem marca CloudBSD neste tema inicial.
