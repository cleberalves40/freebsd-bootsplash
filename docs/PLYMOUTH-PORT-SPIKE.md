# Spike: portar Plymouth para FreeBSD?

| Campo | Valor |
|-------|--------|
| **Data** | 2026-12-03 |
| **Status** | Estudo (não implementação) |
| **Contexto** | Host FreeBSD 15 UEFI + `vt`/`drmfb` (i915); MVP `freebsd-bootsplash` 0.6.0 já cobre splash DRM + marcos rc + handoff Ly |
| **Pergunta** | Vale portar o Plymouth upstream, ou aprofundar o agente nativo? |

## Resumo executivo

**Portar Plymouth “de verdade” no FreeBSD é inviável como atalho de produto** no horizonte próximo. O daemon depende de um modelo de boot Linux (initramfs + integração systemd + renderers DRM/fbdev no early userspace) que o FreeBSD não replica.

O caminho realista para UX tipo Gentoo/Plymouth neste host continua sendo **`freebsd-bootsplash`** (já em produção local), com evolução incremental (temas, fade, GELI, porta em ports). Um port experimental de *pedaços* do Plymouth (só renderer DRM pós-`mountroot`) teria custo alto e benefício baixo frente ao que já existe.

**Veredito:** não iniciar port completo; documentar bloqueios; opcionalmente um spike de *build-only* se alguém quiser medir o tamanho do patch — sem meta de boot splash funcional.

---

## O que o Plymouth é (no Linux)

Plymouth não é “só um desenho na tela”. Em distros modernas ele é um **serviço de early boot**:

1. **Entra no initramfs** (dracut / mkinitcpio / etc.) com `plymouthd` + plugins de tema + renderer.
2. Assume o framebuffer/DRM cedo (hoje tipicamente KMS; há discussão de `simpledrm` para GPU lenta).
3. Integra com **systemd** (`plymouth-start.service`, ask-password, switch-root, halt/reboot units).
4. Recebe progresso / mensagens via **cliente** (`plymouth` CLI) e plugins de tema (script, two-step, etc.).
5. No *switch-root*, preserva o splash até o DM; no shutdown, pode voltar ao initramfs.

Referências de arquitetura (upstream): integração systemd e populate-initrd no projeto [plymouth/plymouth](https://gitlab.freedesktop.org/plymouth/plymouth); wiki histórica em freedesktop.org.

---

## Estado no FreeBSD (fato)

| Item | Situação |
|------|----------|
| `pkg search plymouth` | **Vazio** (confirmado neste host) |
| Ports tree | Sem port `plymouth` conhecido / mantido |
| Alternativa legacy | `bsd-splash-changer` — era syscons BMP/PCX; irrelevante para `vt`/UEFI |
| Splash stock | `boot_mute` + PNG estático no loader (`splash=`) até o userspace |
| Nosso MVP | `freebsd-bootsplash` — FIFO + DRM/SDL2 + marcos `rc` + handoff pré-Ly |

---

## Matriz de bloqueios (port completo)

| Camada Plymouth | No Linux | No FreeBSD 15 (este host) | Severidade |
|-----------------|----------|---------------------------|------------|
| **Initramfs / early userspace** | `plymouthd` no initrd antes do root | Sem initrd genérico tipo dracut; boot → kernel → `mountroot` → `rc` | **Bloqueio** |
| **systemd units** | start, ask-password, switch-root, shutdown | `rc.d` / `rcorder`; sem unidades equivalentes | **Bloqueio** (precisa reescrever orquestração) |
| **Renderer DRM** | `libdrm` / KMS no early boot | `libdrm` + KMS existem **após** módulos (`i915kms`); SDL2 KMSDRM já usado pelo nosso agente | Médio (factível *depois* de FILESYSTEMS) |
| **fbdev / `/dev/fb0`** | fallback clássico | Host tipicamente **sem** `/dev/fb0`; só `/dev/dri/card0` | Alto para paths fbdev |
| **udev** | hotplug DRM | `devd` / devmatch — API diferente | Médio |
| **Ask-password / LUKS** | prompt gráfico no initrd | GELI é outro stack; sem paridade initrd | **Bloqueio** para paridade “Plymouth GELI” |
| **Temas / script engine** | `.plymouth` + plugins `.so` | Portável em teoria (C + Cairo/etc.) | Baixo–médio *se* o daemon já rodasse |
| **Shutdown splash** | ramfs de shutdown | `rc.shutdown` sem equivalente Plymouth | Alto |

Conclusão da matriz: o **núcleo de valor** do Plymouth (splash *antes* do root + prompts de disco + integração init) **não encaixa** no boot FreeBSD sem inventar um early userspace novo. O que encaixa (desenhar no DRM depois do `rc` early) **já está** no `freebsd-bootsplash`.

---

## Três opções concretas

### A — Aprofundar `freebsd-bootsplash` (recomendado)

Já entregue: orb + barra suave, marcos `NETWORKING`/`dbus`/`seatd`, `drm_released=1` pré-Ly, opt-in `--bootsplash` no desktop.

Próximos incrementos “estilo Plymouth” sem portar Plymouth:

- Motor de tema (TOML + PNG/animação simples / fade)
- MSG visível no DRM (além da barra)
- Porta `sysutils/freebsd-bootsplash` no ports/overlay
- Opcional: GELI UI (Fase 4 do DESIGN)
- Opcional: shutdown splash (só com decisão explícita)

**Prós:** controlamos o stack; BE/rollback; zero systemd.  
**Contras:** sem catálogo gigante de temas Plymouth; sem splash pré-`mountroot`.

### B — Port “parcial” / experimental do Plymouth

Objetivo de laboratório: compilar `plymouthd` + renderer DRM **sem** initrd/systemd, rodando como daemon pós-FILESYSTEMS (sobreposição com nosso MVP).

Passos de spike (se um dia for feito):

1. `fetch` tarball/git plymouth; tentar `./configure --disable-systemd-integration` (ou equivalente atual).
2. Listar símbolos/APIs Linux (`linux/fb.h`, udev, systemd) que quebram o build.
3. Estimar LOC de shims FreeBSD.
4. **Parar** sem instalar no boot — só relatório de build.

**Prós:** aprendizado; paper trail para a comunidade.  
**Contras:** duplica o que o MVP já faz; manutenção contra upstream Linux; risco de conflito DRM com Ly/seatd (já resolvido no nosso handoff).

### C — Quiet PNG + agente atual (status quo)

Manter loader quiet opcional + `freebsd-bootsplash` 0.6.0. Sem estudo de port contínuo.

---

## Comparativo UX desejada vs realidade

| Experiência “tipo Gentoo/Plymouth” | Loader PNG | `freebsd-bootsplash` 0.6.0 | Plymouth port completo |
|------------------------------------|------------|----------------------------|-------------------------|
| Logo quiet no kernel | Sim | Sim (opcional Fase 0) | Sim (via initrd) |
| Animação / tema rico | Não | Parcial (orb+barra+MSG+fade 0.7+) | Sim |
| Progresso de serviços | Não | Sim (marcos rc fs→done) | Sim |
| Splash *antes* de montar root | Limitado | Não | Sim (initrd) |
| Prompt GELI/LUKS gráfico | Não | Não (adiado) | Sim no Linux |
| Handoff DM limpo | N/A | Sim (Test #4) | Sim (com units) |
| Pacote oficial FreeBSD | N/A | Ainda não (git/opt-in) | Não existe |

---

## Recomendação

1. **Não** abrir esforço de port funcional do Plymouth para o boot deste laptop.
2. Tratar “paridade Plymouth” como **checklist de produto** no `freebsd-bootsplash` (temas, fade, MSG, ports, GELI), não como fork do código Plymouth.
3. Se houver curiosidade técnica, limitar a um **build-smoke isolado** (opção B) com BE âncora e sem `rc.d` — fora do caminho crítico do MVP.
4. Manter este documento como resposta canônica a “e o Plymouth?”.

---

## Relação com o DESIGN rev.4

Non-goals já listavam: *“Port completo de temas Plymouth / motor de script Plymouth.”*  
Este spike reforça: o bloqueio não é só o motor de tema — é **initramfs + orquestração de boot**.

PR-6a/6b do MVP cobrem handoff e opt-in desktop. Próximos PRs de produto devem citar este spike ao rejeitar “vamos portar o Plymouth” como atalho.

---

## Apêndice: checagens locais

```sh
pkg search -x plymouth    # vazio
pkg search splash         # bsd-splash-changer (legacy)
# Host: /dev/dri/card0 presente; /dev/fb0 tipicamente ausente
# Agente: /usr/local/libexec/freebsd-bootsplash/bootsplashd-drm
```

*Fim do spike — sem código de port neste documento.*
