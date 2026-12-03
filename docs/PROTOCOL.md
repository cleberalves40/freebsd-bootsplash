# Protocolo FIFO — freebsd-bootsplash

Versão do protocolo: **1** (texto linha-a-linha).  
Implementação de referência nesta PR: `src/client/bootsplash-client`, `tools/fake-progress.sh`, `tools/fifo-log-sink.sh`.

## Canal

| Item | Valor |
|------|--------|
| Path padrão | `/var/run/bootsplash.fifo` |
| Override | env `BOOTSPLASH_FIFO` ou flag `-f` / `--fifo` |
| Fallback de teste | diretório temporário (smoke); produção: `mkdir -p` em `/var/run` |
| Tipo | FIFO nomeado (`mkfifo`), permissões sugeridas `0600` root:wheel |
| Framing | Uma linha UTF-8 por comando, terminada em `\n` |
| Desconhecido | Ouvinte loga e **ignora** (não aborta) |

O emissor abre o FIFO para escrita; o ouvinte para leitura. Em FreeBSD, abrir um FIFO para escrita bloqueia até existir um leitor (e vice-versa). O smoke e o `rc.d` futuro devem subir o **sink/daemon antes** dos emissores, ou abrir o FIFO em modo read-write no ouvinte para não bloquear.

## Comandos (MVP)

| Linha | Semântica |
|-------|-----------|
| `PROGRESS <0-100>` | Percentual inteiro. Vt: texto; DRM (PR-4): barra. |
| `MSG <texto>` | Status legível; resto da linha após o primeiro espaço. |
| `VERBOSE` | Ouvinte para de “possuir” a saída visual / encerra modo splash (Esc no DRM). |
| `QUIT` | Encerra o ouvinte de forma limpa; DRM faz frame preto + `SDL_Quit` (handoff pré-Ly). |
| `PING` | Opcional; sink de log registra; health check. |

Exemplos:

```text
MSG mounting filesystems
PROGRESS 10
MSG starting networking
PROGRESS 40
PING
PROGRESS 100
MSG done
QUIT
```

`HELLO 1` fica reservado para negociação futura — **não** exigido no MVP.

## Quem emite o quê

| Emissor | Papel |
|---------|--------|
| `bootsplash-client` | Escreve **uma** linha de comando no FIFO. |
| `fake-progress.sh` | Sequência de `MSG`/`PROGRESS` + `QUIT`; timeout rígido. |
| Fase 2 / PR-5+PR-8 | Marcos `rc.d` (`bootsplash_m_{fs,devd,net,dbus,seatd,done}`) + `bootsplash-emit.sh`; watchdog se `rc_progress=YES`. Escada 20/30/40/60/80/100. |

No Test #1, **`fake-progress.sh` é quem emite `QUIT`** (não um hook em `LOGIN`).

## Ferramentas desta PR

```sh
# Cliente
./src/client/bootsplash-client -f /path/to.fifo MSG hello
./src/client/bootsplash-client -f /path/to.fifo PROGRESS 50
./src/client/bootsplash-client -f /path/to.fifo QUIT

# Sink só-log (substituto do bootsplashd até a PR-3)
./tools/fifo-log-sink.sh -f /path/to.fifo -o /tmp/bootsplash.log

# Progresso simulado
BOOTSPLASH_FIFO=/path/to.fifo ./tools/fake-progress.sh

# Smoke off-DRM (sem reboot)
./tests/protocol-smoke.sh
```

## Fora de escopo (PR-1)

- `bootsplashd` / escrita em `/dev/console` (PR-3).
- Backend DRM / tema PNG (PR-4).
- `rc.d` (PR-3).
