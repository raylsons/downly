# Downly para agentes de IA (MCP)

Um agente que roda neste Mac (Claude Code, app do Claude) pode usar o Downly: "baixa esse vídeo em 4K na pasta do cliente", "baixa as 5 primeiras músicas dessa playlist em MP3", "cadê o vídeo que baixei ontem?". O desenho segue o do VELO: um programa pequeno dentro do app repassa os pedidos ao Downly aberto.

Pedido do dono em 17/12/2026: pelo app (como o VELO), com ler link, baixar e acompanhar, pausar/continuar/cancelar, ver Baixados, e o agente pode escolher a pasta.

## Ligar no Claude Code (com o Downly 1.1 com agentes instalado em /Applications)

```sh
claude mcp add --scope user downly -- /Applications/Downly.app/Contents/Helpers/downly-mcp
```

No app do Claude, o mesmo caminho entra em `mcpServers` do `claude_desktop_config.json`.

## O que o agente pode fazer

| Função | O que faz |
| --- | --- |
| `ler_link` | Título, canal, duração, qualidades reais com tamanho (exato ou "≈"), formatos de música, título/artista sugeridos; numa playlist, os itens com id e posição |
| `baixar` | Vídeo (qualidade), música (M4A/MP3/WAV, título/artista/álbum) ou itens de playlist (`itens` ou `todos`). Volta na hora com os `download_id` |
| `ver_downloads` | Estado de cada download (na fila, baixando com etapa/porcentagem/velocidade/tempo, pausado, pronto com o caminho do arquivo, falhou com o motivo, cancelado). `esperar_segundos` até 45 |
| `pausar`, `continuar`, `cancelar` | Nos `download_id`. Continuar também tenta de novo o que falhou. Cancelar apaga só os parciais |
| `ver_baixados` | O registro de Baixados, do mais novo para o mais antigo, com caminho e se o arquivo ainda existe; busca por palavras, tipo e limite |

- **É o download de sempre:** entra na fila da janela (barra, pausa, "downloads ao mesmo tempo"), sobrevive a fechar o app e vai para Baixados. Se a pessoa estiver na tela inicial ou em Baixados, a janela passa para Downloads; se estiver vendo uma prévia, nada muda e o download aparece na faixa de baixo.
- **Qualidade:** sem pedir, vale a preferida dos Ajustes (ou a mais próxima abaixo, como na janela). Pedindo uma que o vídeo não tem, vai a maior abaixo, com um aviso. Em playlist, cada vídeo vai na qualidade pedida ou na maior abaixo que tiver.
- **Pasta:** sem pasta, a dos Ajustes (vídeos ou músicas). Com pasta, ela precisa existir e ficar na pasta do usuário ou num disco em `/Volumes`; a Biblioteca (menos iCloud Drive e `CloudStorage`), pastas ocultas e atalhos que levam para fora são recusados. O Downly não cria pastas para o agente.
- **Espaço:** se o tamanho previsto (exato ou estimado) passa do espaço livre no disco da pasta, o pedido é recusado com os números.
- **O que ele não faz:** apagar arquivos prontos, tirar itens de Baixados, mudar Ajustes, atualizar o yt-dlp.
- **Como funciona:** o `downly-mcp` só repassa os pedidos ao app por `~/Library/Application Support/Downly/agentes.sock` (permissão 0600, e o app confere o usuário de cada conexão). Se o Downly estiver fechado, ele é aberto em segundo plano (`open -g`). Nada funciona pelo celular nem pelo site do Claude.

## Código

| Caminho | Conteúdo |
| --- | --- |
| `Sources/downly-mcp/main.swift` | O programa que o agente abre: protocolo MCP (stdio), a lista das funções com as descrições, abrir o Downly e repassar ao socket |
| `Sources/DownlyAgents/AgentService.swift` | As funções: validação, escolha de qualidade e formato, itens de playlist, espaço, espera, textos das respostas |
| `Sources/DownlyAgents/AgentServer.swift` | O socket do lado do app (um pedido por conexão, cada um na sua vez) |
| `Sources/DownlyAgents/AgentFolders.swift` | As regras da pasta escolhida pelo agente e o espaço livre |
| `Sources/DownlyAgents/AgentHost.swift` | O que as funções precisam do app (`AgentHost`) e os tipos simples trocados com ele. Não depende do núcleo |
| `Sources/DownlyAgents/AgentText.swift` | Tamanho em português, duração, data e a leitura da qualidade pedida |
| `../Downly/Agents/AgentBridge.swift` | O adaptador do app (`AgentHost` com `AppModel` e núcleo), no alvo do app |
| `assinar.sh` | Assina o `downly-mcp` dentro do `.app` (fase de build do app) |
| `Tests/` | 32 testes: funções com um Downly falso, regras da pasta e o `downly-mcp` real conversando pelo socket |

```sh
cd app/DownlyMCP && swift test
```

## Como está ligado ao app

Ligado em 17/12/2026, na versão 1.1.0, depois de o outro chat terminar a 1.1 (cópia de antes em `Sistemas/Downly-copias/app-1.1.0-antes-do-mcp-2026-12-17`).

- `project.yml`: o pacote `DownlyMCP` (o app usa o produto `DownlyAgents`) e o alvo `downly-mcp` (ferramenta, sem assinatura do Xcode), copiado para `Contents/Helpers`. A fase "Assinar downly-mcp" roda `DownlyMCP/assinar.sh`: hardened runtime, sem entitlements e identificador `com.downly.app.mcp`. O Xcode põe `com.apple.application-identifier` em toda ferramenta que ele assina, e com um Developer ID isso impediria o programa de abrir.
- `Downly/Agents/AgentBridge.swift`: o `AgentHost` com o `AppModel` e o núcleo. Guarda os `VideoLink` lidos pela prévia (um post com vários itens não perde o item), põe `site` nos dados do download e usa `ErrorMessage.forError(_:site:)` nos textos de erro.
- `AppModel.enqueueFromAgent`: põe na fila como a janela; da tela inicial ou de Baixados passa para Downloads.
- `DownlyApp.swift`: `AppBootstrap.startAgents()` depois de `model.start()` (a fila da abertura anterior já voltou) e `stop()` ao sair. Nos testes do app nada é aberto; no modo de depuração com `-DownlySupportDirectory`, o socket fica nessa pasta e não disputa com o Downly instalado.
- `gerar-app.sh` confere que o `downly-mcp` abre num ambiente limpo, responde ao `initialize`, tem hardened runtime e não tem entitlements.

### Teste real (17/12/2026)

App Debug isolado (`-DownlySupportDirectory`, destinos em `/tmp`), falando com o `downly-mcp` de dentro do bundle pelo socket da pasta de suporte:

- `ler_link` da música do Kevin MacLeod (CC BY): qualidades de 1080p a 144p com tamanho exato, M4A exato, MP3 e WAV estimados, título/artista/álbum sugeridos.
- `baixar` em MP3 com álbum trocado: pronto em segundos, tags conferidas com o ffprobe, registro em Baixados com o álbum novo.
- `ler_link` da playlist *Blender Open Movies* (18 itens) e `baixar` dos itens 1 e "PVGeM40dABA" em 720p numa pasta em `~/Movies` escolhida pelo agente: os dois prontos lá, em H.264. No meio, `pausar` e `continuar` o segundo.
- `baixar` de um terceiro em 1080p, `cancelar` com 18%: ficou "cancelado", sem parciais e sem processo sobrando. Cancelar um pronto foi recusado ("o arquivo não é apagado por aqui").
- `ver_baixados` com busca "blender": os dois, com caminho e arquivo existente.

Não testado: o `downly-mcp` abrindo o Downly fechado sozinho (o teste não podia abrir o app instalado), ver a janela durante os pedidos (a captura da janela de depuração saiu em branco) e o app do Claude (só o protocolo, pelo roteiro).
