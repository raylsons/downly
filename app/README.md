# Downly — app de macOS

SwiftUI, macOS 15.0 ou mais novo, Apple Silicon, Swift 6 com concorrência estrita. Sem sandbox, com hardened runtime e assinatura local ad hoc ("Sign to Run Locally"). Sem dependências de terceiros em Swift.

## Comandos

Rode de dentro de `app/`. Use uma pasta temporária sua no `-derivedDataPath`. Antes do primeiro build rode `Ferramentas/preparar.sh` (baixa e confere yt-dlp, ffmpeg, ffprobe e deno); sem ele o build para com `error:`.

```sh
# Gerar o projeto (sempre que mudar project.yml ou criar/remover arquivos)
/opt/homebrew/bin/xcodegen generate --spec project.yml

# Compilar (Debug ou Release)
xcodebuild -project Downly.xcodeproj -scheme Downly -configuration Debug \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath /tmp/downly-dd build

# Testar (Swift Testing; o app hospeda os testes e fica invisível enquanto eles rodam)
xcodebuild -project Downly.xcodeproj -scheme Downly -configuration Debug \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath /tmp/downly-dd test

# Testar em Release: o pacote de testes ad hoc não carrega num app com hardened runtime
# (validação de bibliotecas), então desligue os dois só para esta execução
xcodebuild -project Downly.xcodeproj -scheme Downly -configuration Release \
  -derivedDataPath /tmp/downly-dd-rt ENABLE_TESTABILITY=YES ENABLE_HARDENED_RUNTIME=NO test

# Núcleo (o teste "Música sem rede" usa o ffmpeg de Ferramentas/bin; sem rede)
(cd DownlyCore && swift test)
# Agentes de IA (MCP): funções, socket e o downly-mcp real conversando com um Downly falso
(cd DownlyMCP && swift test)
# Núcleo com rede: baixa conteúdo livre do YouTube (veja "Teste real" abaixo)
(cd DownlyCore && DOWNLY_INTEGRACAO=1 swift test --filter Integracao)

# Conferir o .app
codesign --verify --deep --strict /tmp/downly-dd/Build/Products/Debug/Downly.app

# Abrir sem roubar o foco
open -g /tmp/downly-dd/Build/Products/Debug/Downly.app

# Versão final, do zero: ferramentas, projeto, Release, cópia e conferência
./gerar-app.sh            # ou ./gerar-app.sh --sem-cache para baixar as ferramentas de novo
```

`gerar-app.sh` roda `Ferramentas/preparar.sh` (baixa e confere por SHA-256, ou reaproveita o cache já conferido), gera o projeto, compila em Release num DerivedData temporário (para se houver aviso do compilador), copia para `Entrega/Downly.app` (pasta com `.gitignore` que ignora tudo) e confere: `codesign --verify --deep --strict`, hardened runtime, nenhum `get-task-allow`, versão esperada, as quatro ferramentas rodando com `env -i`, nenhum Mach-O apontando para `/opt/homebrew` ou `/usr/local` e nenhum rastro do modo de depuração. Não instala nada em `/Applications`. Em 16/12/2026: 259 MB.

Para compartilhar: `./gerar-dmg.sh` (depois do `gerar-app.sh`) monta em `Entrega/compartilhar/` o `.dmg` com as instruções de `Distribuicao/como-abrir.html`, o `.tar` com o código-fonte que a GPL pede (`Distribuicao/baixar-fontes.sh`, cerca de 300 MB, com cache) e as somas SHA-256. Publique sempre o `.tar` junto do `.dmg`. Ao trocar ffmpeg ou yt-dlp, atualize as constantes de `baixar-fontes.sh`. O `gerar-app.sh` tira os símbolos de depuração e falha se sobrar caminho deste Mac no app. Falta Developer ID (a conta Apple deste Mac é gratuita): sem notarização, a primeira abertura em outro Mac exige "Abrir Mesmo Assim".

O Release não leva `com.apple.security.get-task-allow` (`CODE_SIGN_INJECT_BASE_ENTITLEMENTS: NO` no `project.yml`); o Debug continua com ele para o depurador. Confira com `codesign -d --entitlements - Entrega/Downly.app`.

O `Downly.xcodeproj` é gerado: não edite à mão, edite o `project.yml`.

## Sites (versão 1.1, 17/12/2026)

YouTube, Instagram, X e Pinterest, sempre sem conta nem cookies. `VideoLink` (núcleo) valida e normaliza; posts são `Kind.post(site, id, item)` e o curto `pin.it` é `Kind.pinterestShort`, que vira o pin depois de lido. `PostReader` trata o que só os posts têm:

- **Vários vídeos no post**: viram uma lista, com a tela da playlist. Fotos no meio são ignoradas; post só com foto ou texto dá `.noVideo`.
- **Formatos sem codec** (X, Pinterest e o arquivo pronto do Instagram): H.264 com AAC, conferido com o ffprobe. Se a única versão com som for a sem medidas, ela vence a imagem muda.
- **Título**: primeira linha do texto, sem links nem hashtags no fim; sem texto, "Vídeo de Fulano".
- **Extratores limitados** (`--use-extractors`) e conferidos na resposta, para um link curto não levar a outro site.
- **Bloqueio**: pausa só os downloads do site que recusou (`pausedSites`); o aviso leva o nome dele.

Gravações da 1.0 continuam legíveis: `DownlyError` mantém os nomes antigos no JSON e `DownloadMetadata.site` é opcional.

Teste real: `DOWNLY_INTEGRACAO=1 swift test --filter PostsReais` (em `DownlyCore`), com `DOWNLY_PIN_CURTO=https://pin.it/…` para o link curto. Rodou em 17/12/2026: vídeo, M4A e MP3 dos três sites. **Não testado**: um `pin.it` válido (só o desvio, com um código que não existe mais), posts restritos por idade ou conta privada, e bloqueio real do Instagram. Fora de propósito: Stories, perfis, pastas do Pinterest, links `instagram.com/share/…` e `t.co`.

## Agentes de IA (MCP)

Um agente que roda neste Mac (Claude Code, app do Claude) usa o Downly pelo `Contents/Helpers/downly-mcp`: ler link, baixar (vídeo, música, itens de playlist, numa pasta escolhida), acompanhar, pausar, continuar, cancelar e ver Baixados. Os downloads entram na fila da janela. Para ligar no Claude Code, uma vez só, com o app instalado:

```sh
claude mcp add --scope user downly -- /Applications/Downly.app/Contents/Helpers/downly-mcp
```

Tudo sobre as funções, as regras de pasta e espaço, a ligação ao app e o teste real está em `DownlyMCP/README.md`.

## Ferramentas e ícone dentro do app

- O `project.yml` liga o pacote local `DownlyCore` e roda `Ferramentas/assinar.sh` depois de cada build. Ele copia ffmpeg, ffprobe e deno para `Contents/Helpers/` e o yt-dlp (`yt-dlp_macos` + `_internal/`) para `Contents/Resources/yt-dlp/`, assina cada um com hardened runtime e grava `Contents/Resources/ferramentas-versoes.tsv`. Por isso `ENABLE_USER_SCRIPT_SANDBOXING` está desligado no alvo do app.
- O app acha as ferramentas pelo `ToolLocator` do núcleo, por caminho absoluto. Conferido com `env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin`: as quatro rodam de dentro do bundle e nenhuma aponta para `/opt/homebrew` (`otool -L`).
- **Ícone**: vão os dois formatos, copiados de `Icone/`. O `AppIcon.icon` (Icon Composer) é o que o macOS 26 ou mais novo usa; o `AppIcon.appiconset` em PNG cobre o macOS 15. O build gera `AppIcon.icns` e `Assets.car`. Renderizado por `NSWorkspace.icon(forFile:)` no macOS 27, nas duas montagens (com e sem o `.icon`), sem moldura cinza: `Capturas/fase-2/icone-no-finder.png`.

## Modo de depuração (só DEBUG)

O app lê argumentos de abertura para abrir numa tela escolhida, rodar um roteiro de teste com o app de verdade e salvar PNGs 2x da janela. Nada disso existe no Release.

```sh
APP=/tmp/downly-dd/Build/Products/Debug/Downly.app
open -g -n -W "$APP" --args \
  -DownlyScreen colar-link \
  -DownlyAppearance escuro \
  -DownlyDragging YES \
  -DownlyCapture /tmp/captura.png
```

| Argumento | Valores | O que faz |
| --- | --- | --- |
| `-DownlyScreen` | `colar-link` (padrão), `link-com-problema`, `link`, `componentes` | Tela inicial. `link` lê o `-DownlyInput` como se tivesse sido colado. `componentes` mostra a galeria nas posições de `componentes.png` |
| `-DownlyAppearance` | `sistema` (padrão), `claro`, `escuro` | Força o modo |
| `-DownlyDragging` | `YES` | Mostra o estado de link arrastado sobre a janela |
| `-DownlyInput` | texto | Link usado pelas telas e roteiros |
| `-DownlyCapture` | caminho `.png` | Salva a janela em 2x e fecha o app. Ao lado sai um `.json` com diagnóstico |
| `-DownlyCaptureDelay` | segundos (padrão 1) | Espera antes de capturar |
| `-DownlyScreenHeight` | pontos | Finge uma tela mais baixa, para conferir a rolagem |
| `-DownlySupportDirectory` | pasta | Troca `~/Library/Application Support/Downly` (fila, parciais, registro, yt-dlp atualizado). Os ajustes passam a ficar só na memória (`MemoryPreferences`) e a janela não guarda a posição: nada é lido nem gravado em `~/Library/Preferences` |
| `-DownlyFreeSpace` | bytes | Finge o espaço livre do disco de destino (aviso "Não cabe no disco") |
| `-DownlyDestination` | pasta | Pasta de vídeos desta abertura (e de músicas, sem o argumento abaixo), sem gravar nos ajustes |
| `-DownlyMusicDestination` | pasta | Pasta de músicas desta abertura, sem gravar nos ajustes |
| `-DownlyMediaKind` | `video`, `musica` | Vídeo ou Música marcado depois que a prévia abre |
| `-DownlySimulateOffline` | `YES` | O núcleo responde "sem internet" a toda prévia |
| `-DownlySimulated` | pasta com as imagens de `design/exemplos/` | Núcleo simulado com os dados do protótipo (Varanda Sessions, Serra da Canastra), sem rede. Copie as imagens para uma pasta fora de `~/Documents` (o app não tem permissão lá) |
| `-DownlyFailNth` | número | O n-ésimo download falha uma vez com "sem internet" (o "Tentar de novo" baixa de verdade) |
| `-DownlyScript` | `ponta-a-ponta`, `reabrir`, `capturar`, `musica`, `playlist`, `playlist-longa`, `simulado`, `baixados`, `fase-5`, `final-preparar`, `final` | Roteiro automático (abaixo); no fim grava o relatório e fecha o app |
| `-DownlyCaptureDir` | pasta | Onde os roteiros salvam as capturas, cada uma em `-claro` e `-escuro` |
| `-DownlyCaptureName` | nome | Nome da captura do roteiro `capturar` (padrão `captura`) |
| `-DownlyReport` | caminho `.json` | Relatório do roteiro: passos, medidas e falhas (`ok`, `falhas`) |
| `-DownlyQuality` | altura, ex. `720` | Qualidade escolhida no roteiro (padrão: a marcada) |
| `-DownlyQuitDuringDownload` | `YES` | No fim do `ponta-a-ponta`, começa outro download e pede para sair no meio |
| `-DownlyAutoConfirmQuit` | `YES` | Responde "Pausar e sair" no aviso de saída, sem mostrar o alerta |
| `-DownlyPlaylistCount` | número (padrão 6) | Quantos itens (os mais curtos) o roteiro `playlist` baixa |
| `-DownlySecondInput` | link | No roteiro `playlist`, um vídeo avulso baixado antes da playlist (720p) |
| `-DownlyOnlyList` | `YES` | O roteiro `playlist` para depois de capturar a escolha parcial, sem baixar |

Roteiros:

- `ponta-a-ponta`: confere a guarda de fechar janela, lê a prévia, baixa, pausa (confere o `.part` e nenhum processo filho), continua do ponto onde parou, captura a fase de juntar, conclui (abre o arquivo no AVFoundation, confere registro e miniatura), abre a prévia de outro link com um download andando, cancela (parciais apagados, nenhum filho) e, se pedido, sai no meio de um download.
- `reabrir`: espera o download pausado voltar da fila salva, captura e continua até o fim.
- `capturar`: cola o `-DownlyInput`, espera a resposta e captura.
- `musica`: prévia em Música, edita título e álbum, baixa M4A, MP3 e WAV e confere cada arquivo no AVFoundation (tags, capa quadrada, tocável, M4A sem reconverter) e se sobrou processo filho.
- `playlist`: escolha parcial, baixa os itens mais curtos em Música, captura fila com grupo, grupo aberto e item com falha (`-DownlyFailNth`), tenta de novo, confere os arquivos; com `-DownlyQuitDuringDownload` sai no meio de outra parte. O `reabrir` seguinte continua o grupo até o fim.
- `playlist-longa`: mede uma playlist grande (tempo até a tela, travamento ao rolar e ao marcar tudo, miniaturas na memória) e captura o topo e o meio.
- `baixados` (com `-DownlySimulated`, `-DownlySupportDirectory` e `-DownlyDestination`): semeia Baixados com os dados da imagem 6 (arquivos fictícios criados no destino), captura a tela, linha e vídeo com o mouse, arquivos apagados fora do app, só vídeos, só músicas, 240 vídeos + 1.600 músicas (recolhido e aberto, com tempo medido), o aviso de espaço (`-DownlyFreeSpace`), Baixados com download e prévia guardada, "O YouTube mudou" com o botão de atualizar, os Ajustes com as ferramentas reais, a procura de atualização real no GitHub do yt-dlp (instalada só na pasta de suporte do roteiro), os estados da atualização e "Sobre e licenças".
- `fase-5` (com `-DownlySimulated`, `-DownlySupportDirectory`, `-DownlyDestination`, `-DownlyFreeSpace 900000000`, `-DownlyAppearance escuro` e `-DownlyCaptureDir`): todas as telas e estados em claro e escuro com os dados do protótipo e sem rede nenhuma (nem YouTube nem GitHub), mais o anel de foco, tela baixa (500 pt), "Aumentar contraste", textos longos e o aviso de espaço com download em andamento; confere a troca de aparência com a janela real aberta (escuro → claro → escuro → claro, pixel a pixel) e monta `folha-de-contato-claro.png` e `-escuro.png`. Leva uns 45 s.
- `final-preparar` e `final` (com `-DownlySimulated`, a mesma `-DownlySupportDirectory`, `-DownlyDestination` e `-DownlyCaptureDir`, um depois do outro): o primeiro deixa um vídeo e a 2ª música de uma playlist com falha ("sem internet") e parciais gravados, e sai; o segundo reabre, confere as falhas restauradas e os parciais intactos, captura `falha-ao-reabrir` e `falha-ao-reabrir-video`, simula o bloqueio do YouTube (toda a fila pausa, `fila-pausada-pelo-youtube`) e "Continuar tudo", e por fim apaga a pasta escolhida no meio do download (`pasta-sumida`) e termina o item em outra pasta.
- `simulado` (com `-DownlySimulated`): música, oferta de playlist, fila como a imagem 5, grupo aberto, item com falha e grupo pausado porque o YouTube recusou a conexão, com dados fictícios. As capturas saem com `-simulado` no nome.

`Capturas/fase-2/ponta-a-ponta.sh <Downly.app> <pasta de trabalho> <pasta de capturas>` roda os dois primeiros com *Caminandes 2* (Blender Foundation, CC BY, 55 MB em 1080p) e lista o que sobrou: processos, `fila.json`, parciais, destino e registro.

Como a captura funciona: a tela deste Mac é 1x e a captura de tela do sistema pede permissão, então o app desenha uma cópia da janela numa janela própria, invisível e fora da tela, que se declara 2x (`ScaledCaptureWindow`), e grava o bitmap em sRGB. Os botões de fechar, minimizar e zoom saem cinza porque o app abre em segundo plano (`open -g`); com o app ativo eles têm cor.

### Teste real da fase 3

`Capturas/fase-3/ponta-a-ponta.sh <Downly.app> <pasta de trabalho> <pasta de capturas>` roda `musica` (Kevin MacLeod, CC BY), `playlist` com 3 + 3 itens curtos de *Blender Open Movies*, `reabrir` e a oferta de playlist, com poucos pedidos ao YouTube. Para no primeiro sinal de bloqueio ("Sign in to confirm you're not a bot", HTTP 429) com saída 2: insistir prolonga o bloqueio. Rodou até o fim em 16/12/2026 com o app Debug final (relatórios em `Capturas/final/relatorios/real-fase-3-*.json`): M4A, MP3 e WAV, 3 + 3 itens da playlist com uma falha simulada e "Tentar de novo", sair no meio e reabrir, e a oferta de playlist, sem processo filho sobrando. A única falha do relatório é do roteiro: as músicas (2,4 MB) terminaram antes de ele ver uma passar de 15% ("item da playlist baixando").

## Capturas

Os PNGs desta pasta (cerca de 200 MB) ficam fora do Git; no repositório vão só os roteiros e os relatórios.

`Capturas/fase-1/`, `Capturas/fase-2/` e `Capturas/fase-3/`. Na fase 2, todas reais (Caminandes 2), em claro e escuro: `carregando`, `previa`, `baixando`, `pausado`, `juntando`, `concluido`, `previa-com-download` (outro link colado com um download andando), `retomar-ao-abrir`, `erro` (resposta real do YouTube para um id que não existe) e `sem-internet` (simulado). `comparacao-*.png` põe a referência à esquerda e o app à direita, para as telas 2, 5, 7, 8 e 9.

Na fase 3, em claro e escuro:

- **Reais** (YouTube): `playlist-parcial` (*Blender Open Movies*, 16 de 18), `playlist-longa` e `playlist-longa-rolando` (*Uploads from Blender*, 1597 itens), `link-com-problema-reticencias` e `sem-internet-reticencias` (link longo terminado em "…"; sem internet simulado).
- **Com dados simulados** (`-simulado`, roteiro `simulado`), porque o YouTube recusou todo vídeo desta conexão em 16/12/2026: `musica`, `oferta-de-playlist`, `fila-com-grupo`, `grupo-expandido`, `item-com-falha` e `youtube-recusando`.
- Comparações: `comparacao-3-baixar-musica-simulado-claro`, `comparacao-4-escolher-da-playlist-claro` (real), `comparacao-5-baixando-simulado-claro`, `comparacao-9-escuro-baixando-simulado`, `comparacao-7-link-com-problema-reticencias-claro`.

Na fase 4 (`Capturas/fase-4/`), em claro e escuro:

- **Com dados simulados** (`-simulado`, roteiro `baixados`; nenhum pedido ao YouTube nesta fase): `baixados`, `baixados-linha-com-mouse`, `baixados-video-com-mouse`, `baixados-arquivo-ausente`, `baixados-so-videos`, `baixados-so-musicas`, `baixados-muitos-itens` e `-aberto`, `baixados-com-download-e-previa`, `espaco-insuficiente`, `youtube-mudou`, `ajustes-atualizacao-em-curso`, `ajustes-atualizacao-instalada` e `ajustes-atualizacao-falhou` (estados fixados à mão com os textos do app).
- **Reais**: `ajustes` (versões lidas das ferramentas embutidas), `ajustes-atualizacao-concluida` (resposta real do GitHub: "Você já tem a versão mais nova (2026.12.12)") e `sobre-e-licencas`.
- Comparação: `comparacao-6-baixados-simulado-claro` (recorte da janela da imagem 6 à esquerda, app com o mouse em "Quintal" à direita).

Na fase 5 (`Capturas/fase-5/`, roteiro `fase-5`, todas com dados simulados, nenhum pedido ao YouTube), em `-claro` e `-escuro`, numeradas pela tela do `design/telas/`: `1-inicial`, `1-arrastando-link`, `2-lendo-o-link`, `2-previa-video`, `2-previa-video-foco-no-teclado`, `2-previa-pode-nao-caber` (4K estimado), `2-previa-espaco-com-downloads-em-andamento`, `2-previa-video-tela-baixa`, `2-previa-video-aumentar-contraste`, `2-oferta-de-playlist`, `3-previa-musica`, `3-previa-musica-tela-baixa`, `4-playlist`, `4-playlist-tela-baixa`, `5-downloads`, `5-downloads-aumentar-contraste`, `5-downloads-grupo-expandido`, `5-download-pausado`, `5-downloads-item-com-falha`, `6-baixados`, `6-baixados-linha-com-mouse`, `6-baixados-aumentar-contraste`, `6-baixados-arquivo-ausente`, `7-link-com-problema`, `7-sem-internet`, `7-youtube-mudou`, `8-ajustes`, `9-sobre`, `9-sobre-licenca-ffmpeg` e `textos-longos-*` (título enorme sem canal com 3:42:07, título sem espaços, emoji com árabe na prévia, em Música, nos downloads e em Baixados). `folha-de-contato-claro.png` e `folha-de-contato-escuro.png` juntam tudo; `relatorio-roteiro.json` é o relatório da execução.

Na versão final (`Capturas/final/`), em `-claro` e `-escuro`:

- **Roteiro `final`** (dados simulados): `falha-ao-reabrir` (playlist com a 2ª música "Não baixou" depois de reabrir), `falha-ao-reabrir-video` (vídeo com falha em destaque, com "Tentar de novo"), `fila-pausada-pelo-youtube` (aviso único "O YouTube pediu uma pausa" com "Continuar tudo") e `pasta-sumida` ("Escolher outra pasta").
- `regressao-fase-5/`: as capturas do roteiro `fase-5` que mudaram em relação a `Capturas/fase-5/` (Baixados sem a faixa repetida, música em tela baixa com o rodapé fixo, o Sobre com 1.0.0 e a folha de contato). `relatorios/regressao-fase-5.txt` lista a comparação pixel a pixel: o resto ficou igual (diferenças de 0 ou 1 pixel são suavização de texto).
- `real/`: do teste real (Blender, CC BY): `pausado` (1080p pausado em 10,3 MB), `fila-com-grupo`, `item-com-falha` e `retomar-playlist-ao-abrir`.
- `release/release-inicio.png`: o `Entrega/Downly.app` aberto com ambiente limpo (cópia com outro identificador, `env -i`, `HOME` temporário).
- `relatorios/`: os testes vermelhos de antes das correções (`testes-vermelhos-antes.txt`), os relatórios dos roteiros e dos testes reais.

## Mapa do código

| Caminho | Conteúdo |
| --- | --- |
| `Downly/App/DownlyApp.swift` | `@main`, cena `Window` única, cena `Settings` (⌘,), menu Ir (Voltar à prévia ⌘1, Downloads ⌘2, Baixados ⌘3) e, no menu Arquivo, as ações do item de Baixados com foco (Abrir ⌘O, Mostrar no Finder ⌘R, Copiar link original ⌥⌘C, Tirar da lista ⌘⌫), montagem do modelo (`AppBootstrap`), delegate: mata ferramentas órfãs ao abrir, aviso antes de sair com download, pausa tudo e espera antes de fechar |
| `Downly/App/AppModel.swift` | Estado do app (`@Observable`): telas `start`, `linkProblem`, `loading`, `preview`, `playlist`, `linkFailed`, `downloads`, `library`; Baixados (carregar, arquivos ausentes, abrir, mostrar, copiar link, tirar da lista), prévia guardada ao ir para Downloads ou Baixados, preferências aplicadas na hora e o aviso de espaço (`SpaceWarning`); tags da música, seleção e escolha da playlist, grupos (pausar, continuar, tentar de novo, cancelar, tirar da lista) e o destaque; prévia com ficha contra resposta atrasada; fila do núcleo; registro dos concluídos; restauração ao abrir. Também `DownloadItem` e a escolha das qualidades em destaque |
| `Downly/App/WindowCloseGuard.swift` | Fechar a janela vira pedido de sair (o app tem janela única), para passar pelo mesmo aviso. `AppTermination.request()` |
| `Downly/App/WindowConfigurator.swift` | O que o SwiftUI não alcança na `NSWindow` |
| `Downly/Link/LinkInput.swift` | Confere a entrada com o `YouTubeLink` do núcleo e, na recusa, diz o motivo (vazio, não é link, não é do YouTube, página que não é vídeo) |
| `Downly/Link/LinkSources.swift` | Área de transferência e o item de arraste |
| `Downly/Model/MediaService.swift` | O que o app usa do núcleo (`preview` + `DownloadEngine`); nos testes entra o `FakeCore` |
| `Downly/Model/ErrorMessages.swift` | Uma mensagem própria para cada `DownlyError`, para o link e para o download |
| `Downly/Model/DownloadPresentation.swift` | Textos e porcentagem de cada download por fase e estado, com gênero (vídeo pronto, música pronta) |
| `Downly/Model/DownloadGroups.swift` | Grupos da fila por playlist e o que a seção mostra: "1 de 6 músicas prontas", a janela de 3 linhas, "Mais N músicas na fila" |
| `Downly/Model/Wording.swift` | Concordância de gênero e número ("6 músicas", "1 de 8 selecionado") |
| `Downly/Model/Formatting.swift` | Duração, data, uma regra só de tamanho para opções, linhas, totais e progresso ("4,0 MB", "17,6 MB", "23 MB", "379 MB", "1,7 GB", "1,01 GB"; "≈" quando estimado), inteiros com milhar ("1.597") e tempo restante em português |
| `Downly/Model/Announcements.swift` | Anúncios do VoiceOver (`Announcer`, prioridade alta): mudança de tela, download pronto ou com falha, playlist terminada (um anúncio só) e o progresso do item em destaque em 25, 50 e 75%, no máximo um a cada 20 s |
| `Downly/Design/FocusRing.swift` | `KeyboardFocus` (o anel só aparece depois de uma tecla; um clique esconde) e o anel coral `accentStroke` dos componentes próprios |
| `Downly/Components/RadioGroup.swift` | Grupos de escolha única (Vídeo/Música, qualidades, formatos, downloads ao mesmo tempo): um Tab só, setas, Início e Fim, pulando opções indisponíveis |
| `Downly/Model/LibraryPresentation.swift` | Seções de Baixados: ordem, "2 vídeos · 1,01 GB" (sem os ausentes), recolher/mostrar todos, textos do item ausente e do VoiceOver |
| `Downly/Model/ToolsModel.swift` | Estado das ferramentas (yt-dlp mais novo que funciona, ffmpeg com ffprobe, deno) e a atualização do yt-dlp com etapas, resultado e falha em linguagem comum; uma instância para Ajustes e para o erro "O YouTube mudou" |
| `Downly/Storage/` | `AppPaths` (pastas), `Preferences` (`@Observable`: pastas com aviso de pasta sumida ou sem permissão, qualidade, formato, downloads ao mesmo tempo), `PendingDownloads` (`fila.json` e limpeza de parciais órfãos), `DownloadLibrary` (`Baixados/registro.json` versão 2, migração da lista antiga, cópia do registro ilegível), `ThumbnailStore` (miniaturas, só https, até 10 MB; nas listas, reduzidas a 120 px e no máximo 400 na memória; as grandes, no máximo 24; as locais de Baixados, reduzidas por ImageIO, no máximo 500; a miniatura gravada em Baixados é reduzida a 640 px por ImageIO fora do ator principal), `MemoryPreferences` (ajustes só na memória, para testes e depuração) |
| `Downly/Design/` | Cores, fonte, medidas, movimento, números de largura fixa, anel de foco |
| `Downly/Components/` | Botões, seletor Vídeo/Música, opção de qualidade, caixa de seleção, linha de lista, barra de progresso, campos de link, seletor de pasta, miniatura com duração, menu e segmentos dos Ajustes (`ChoiceControls`), markdown em blocos das licenças (`MarkdownBlocks`) |
| `Downly/Screens/RootView.swift` | Janela: barra de 52 por cima, a tela atual e, fora da tela de downloads, a faixa com os downloads em andamento |
| `Downly/Screens/PasteLinkScreen.swift` | `1-colar-link`, arraste e os erros no formato de `7-link-com-problema` (com "Tentar de novo" e "Copiar detalhes técnicos" quando cabem) |
| `Downly/Screens/LoadingScreen.swift` | Lendo o link: mesma área de 292, sem pulo de altura, com Cancelar |
| `Downly/Screens/PreviewScreen.swift` | `2-baixar-video` e `3-baixar-musica` (capa quadrada, título/artista/álbum editáveis, M4A/MP3/WAV) e a oferta discreta da playlist |
| `Downly/Screens/PlaylistScreen.swift` | `4-escolher-da-playlist`: lista preguiçosa com altura máxima, "N de M selecionados", Selecionar/Desmarcar tudo, formato ou qualidade da playlist inteira, total só com base |
| `Downly/Screens/LibraryScreen.swift` | `6-baixados`: vídeos em grade de dois (`LazyVGrid`), músicas em lista (`LazyVStack`), "Mostrar no Finder" no hover e no foco sem deslocar nada, duplo clique ou Enter abre, menu de contexto, item ausente com "Tirar da lista", ações do VoiceOver |
| `Downly/Screens/SettingsScreen.swift` | Ajustes (pastas, qualidade, formato, downloads ao mesmo tempo, ferramentas e "Procurar atualização"), `ToolUpdateControl` (também na tela de erro) e "Sobre e licenças" |
| `Downly/Screens/DownloadsScreen.swift` | `5-baixando`: download em foco (baixando, pausado, juntando, convertendo, pronto, falhou), lista "Outros downloads", grupos de playlist (menu ⋯ e menu de contexto com as ações do grupo; por linha: pausar, continuar, cancelar, tentar de novo, também pelo VoiceOver) e a faixa usada nas outras telas |
| `Downly/Agents/AgentBridge.swift` | Agentes de IA (MCP): liga as funções de `DownlyMCP` ao `AppModel` e ao núcleo; o socket abre em `AppBootstrap.startAgents()` |
| `DownlyMCP/` | Pacote dos agentes: `downly-mcp` (o programa que o agente abre, em `Contents/Helpers`), `DownlyAgents` (funções e socket) e `assinar.sh`. Veja `DownlyMCP/README.md` |
| `Downly/Debug/` | Modo de depuração, roteiros (`DebugScript`, `DebugScriptPhase3`, `DebugScriptSimulated`, `DebugScriptPhase4`), captura, núcleos "sem internet", "falha no n-ésimo" e simulado, e galeria (só DEBUG) |
| `Downly/Resources/` | `AppIcon.icon`, `Assets.xcassets` (AppIcon em PNG, `Simbolo`) e `Fonts/` |
| `DownlyTests/` | Link, textos com números, sistema visual e o modelo de estado com núcleo falso (`Support/FakeCore.swift`); `FaseTresTests` cobre tags, alternar Vídeo/Música, seleção, totais, falha parcial, pausar e cancelar grupo, bloqueio do YouTube e retomar; `FaseQuatroTests` cobre Baixados (persistência, migração, ausente, registro corrompido, remoção, totais, navegação), Ajustes (preferências na hora, qualidade ausente, pasta inválida, ferramentas, atualização com sucesso e falha), milhar, espaço no disco e as linhas de música da playlist |

## Onde o app guarda as coisas

Tudo em `~/Library/Application Support/Downly/`:

- `Parciais/<id>/`: arquivos parciais de cada download (do núcleo). Ao abrir, pastas com nome de id que não pertencem a nenhum download salvo nem a uma cópia ilegível da fila são apagadas, mas só quando `fila.json` foi lido inteiro. Quando o arquivo já ficou pronto e só faltou movê-lo, o `estado.json` da pasta guarda isso (`ready`) e "Tentar de novo" só move, sem baixar de novo.
- `fila.json`: downloads não terminados **e os que falharam**, gravado quando a fila muda. Ao abrir, o que estava baixando ou na fila volta **pausado**, com a frase "Pausado quando o Downly fechou", e a pessoa escolhe continuar ou cancelar (cancelar apaga os parciais). O que tinha falhado volta como falha, com o erro e "Tentar de novo", e os parciais dele ficam; "Tirar da lista" num item com falha apaga os parciais. Vale para itens de playlist.
- `fila-ilegivel-<data>.json`: lida item a item, a fila não cai inteira por um item estragado. Se algo não pôde ser lido, o arquivo inteiro é copiado assim, nenhum parcial é apagado nessa abertura e os parciais cujo id aparece numa cópia ficam enquanto ela existir. Cada cópia dura 30 dias e ficam no máximo as 5 mais novas; depois disso os parciais sem dono saem na próxima abertura em que a fila for lida inteira.
- `Baixados/registro.json`: `{"versao": 2, "itens": [...]}`, um registro por item concluído (id, tipo, título, canal, duração, tamanho, caminho, data ISO 8601, qualidade, id do vídeo, miniatura, link de origem) e `Baixados/Miniaturas/<id>.jpg`. A lista solta das fases 2 e 3 é lida e regravada na versão 2. Registro ilegível não é apagado: vira `Baixados/registro-ilegivel-<data>.json`, os itens que dá para ler continuam e a tela avisa onde está a cópia. "Tirar da lista" apaga só o registro e a miniatura própria, nunca o arquivo.
- `agentes.sock`: socket onde o `downly-mcp` entrega os pedidos dos agentes de IA, só do usuário (0600). Existe enquanto o app está aberto.
- `yt-dlp/`: versão do yt-dlp baixada por "Procurar atualização" (do núcleo); a mais nova que funciona é a usada.
- `UserDefaults`: `pastaDeVideos` (padrão Filmes), `pastaDeMusicas` (padrão Música), `qualidadePreferida` (altura, padrão 1080), `formatoPreferido` (padrão M4A), `downloadsAoMesmoTempo` (1 a 4, padrão 2). Pasta que sumiu ou sem permissão: os downloads vão para a padrão e os Ajustes dizem isso até a pessoa escolher outra. Nos testes e no modo de depuração com pasta de suporte própria, nada disso é gravado (os ajustes ficam na memória e a janela não guarda a posição).
- `fila.json` guarda também o tipo (vídeo ou música), artista, álbum e o grupo (id e título da playlist); filas da fase 2 continuam abrindo. Ao reabrir, a playlist volta agrupada e pausada, como um vídeo.

## Decisões desta fase

- **Link**: só o `YouTubeLink` do núcleo; o app apenas explica a recusa. Link de vídeo dentro de playlist mostra o vídeo e oferece a playlist (fase 3). Link `/embed/` é recusado pelo núcleo e aparece como "página do YouTube que não é vídeo".
- **Prévia**: mostra as três qualidades mais úteis (a marcada, a melhor acima até 4K, a próxima abaixo) e "Outras qualidades (n)" para o resto. Tamanho que falta não aparece; estimado leva "≈" (VoiceOver: "cerca de"). Qualidade que precisa converter para abrir no QuickTime diz "Converte no fim".
- **Carregando**: mesma área tracejada de 292 da tela inicial, indicador pequeno, "Lendo o link…" e Cancelar. Cancelar, ×, Esc ou outro link descartam a resposta antiga (ficha por pedido).
- **Sem internet**: ícone de Wi-Fi cortado, texto neutro (não vermelho) e "Tentar de novo" no lugar de "Colar outro".
- **Erros do núcleo**: título e dica próprios para cada caso; "Copiar detalhes técnicos" aparece quando o núcleo traz a mensagem do yt-dlp.
- **Downloads**: até 2 ao mesmo tempo (`DownloadQueue(maxConcurrent: 2)`); o resto espera "Na fila". Colar outro link durante um download abre a prévia dele e o download continua numa faixa embaixo (clique leva à tela de downloads). Quando o download em foco termina: "Mostrar no Finder" e "Baixar outro".
- **Sair ou fechar a janela com download andando**: alerta "Sair com um download em andamento?" com "Continuar baixando" e "Pausar e sair". Ao sair, pausa tudo, espera as ferramentas encerrarem (até 4 s) e grava a fila; no fim ainda mata qualquer ferramenta viva. Fechar a janela pede para sair (janela única).

## Decisões da fase 3

- **Música**: título, artista e álbum vêm dos dados de música do YouTube; sem eles, "Artista - Título" do nome do vídeo (regra do núcleo, testada); álbum vazio se não houver. Título apagado volta para o sugerido. As edições ficam ao alternar Vídeo/Música. Link do YouTube Music abre em Música.
- **"Som original"** só no M4A copiado sem reconverter; quando o YouTube não tem AAC, o M4A diz "Convertido para AAC".
- **WAV**: o ffmpeg grava tags LIST/INFO que o macOS lê errado (acentos trocados, sem álbum). O núcleo acrescenta um bloco `id3 ` (ID3v2.3 em UTF-16, com a capa quadrada) que o AVFoundation e o Spotlight leem; por isso "Aparecem assim no app Música." vale para os três formatos. O app Música em si não foi aberto (para não mexer na biblioteca do usuário).
- **Playlist**: abre com tudo o que dá para baixar marcado; privados, removidos, só para membros e ao vivo aparecem apagados com o motivo e não entram nem por "Selecionar tudo". Tamanho por linha é estimado pela duração; o total do botão só aparece se todos os marcados têm base. Sem nada marcado, o botão diz "Marque o que baixar". A escolha de formato/qualidade vale para a playlist inteira (menu discreto ao lado da pasta). Em Música, cada item usa os dados reais lidos na hora de baixar. Playlist sem nada baixável: "Nada desta playlist pode ser baixado".
- **Lista longa**: `LazyVStack` numa rolagem de altura máxima (8,5 linhas, menos em tela baixa), cabeçalho e botão sempre à vista, miniaturas reduzidas. Medido com 1597 itens: 7,9 s até a tela (leitura do yt-dlp), travamento de ~118 ms ao rolar e ~88 ms ao marcar tudo.
- **Destaque na tela de downloads** (só playlist na fila ou junto de vídeos avulsos): fixado pela pessoa → avulso baixando, pausado ou na fila → qualquer item baixando, pausado ou na fila → o último. Uma playlist sozinha põe em destaque o item que está baixando, e o grupo continua embaixo.
- **Grupo**: 3 linhas a partir do último pronto; "Mais N músicas na fila" quando o resto só espera, senão "Mostrar mais N músicas". Pausar o grupo pausa todos de uma vez no núcleo (sem a fila começar o próximo no meio); cancelar mantém os prontos.
- **YouTube recusando a conexão** ("Sign in to confirm you're not a bot", HTTP 429): erro próprio, diferente de login/idade e de "atualize o yt-dlp": "O YouTube pediu uma pausa · O YouTube está recusando pedidos desta conexão por enquanto. Espere um pouco e tente de novo." Numa playlist, o item falha e o resto do grupo pausa, em vez de insistir item por item.
- **Correções da fase 2**: a porcentagem grande reserva a largura do texto inteiro (não de cada dígito); nos erros e sem internet o campo sai da edição e o link termina em "…". Miniatura fora de 16:9 (capa quadrada, Shorts) não estoura mais o quadro.

## Decisões da fase 4

- **Baixados** abre quando há itens e nada em andamento (nem fila restaurada). O topo é o campo "Cole outro link do YouTube"; com downloads, a faixa deles fica acima das seções. Seções com o mais novo primeiro; com vídeos e músicas, cada uma começa recolhida (4 vídeos, 6 músicas) com "Mostrar todos os N vídeos", para uma não empurrar a outra; com uma só seção, tudo aparece. Medido com 240 vídeos e 1.600 músicas: 644 ms até a tela, 320 ms para abrir as 1.600 músicas.
- **Ida e volta**: botão de Baixados na barra (fora de Baixados, quando há itens), a faixa de downloads, e a linha "Voltar à prévia" no topo de Downloads e Baixados quando a pessoa saiu de uma prévia; o mesmo pelo menu Ir (⌘1, ⌘2, ⌘3). Colar outro link descarta a prévia guardada.
- **Arquivo ausente**: conferido ao abrir, ao voltar para o app e ao tentar abrir; miniatura apagada, "Arquivo não encontrado" (a dica diz a pasta) e "Tirar da lista". Fica fora do total da seção.
- **Ajustes** na cena `Settings` do macOS (⌘, e a engrenagem). Qualidade preferida ausente: marca a mais próxima abaixo (senão a mais baixa). Mudança vale na hora, inclusive na prévia aberta se a pessoa não trocou a marcação; downloads ao mesmo tempo mudam a fila andando.
- **Atualizar o yt-dlp**: usa `YtDlpUpdater` do núcleo, agora com etapas (procurando, baixando, conferindo, instalando). "Vale a partir do próximo link." A tela "O YouTube mudou" tem o mesmo controle; depois de atualizar, "Tentar de novo" já usa a versão nova.
- **Espaço no disco**: antes de baixar, compara o total (vídeo, música ou soma da playlist) com `volumeAvailableCapacityForImportantUsage` da pasta. "Não cabe no disco" quando o tamanho é exato, "Pode não caber" quando é estimado ou só parte da playlist tem base ("pelo menos"). Sem tamanho nenhum, não avisa. Na fase 5 o botão passou a pedir confirmação (veja abaixo).
- **Milhar** em todo número de itens ("1.597 vídeos", "Outras qualidades (12)").
- **Música de playlist**: a linha mostra título e artista como as tags. O núcleo só divide "Artista - Título" com sinal de música (canal "- Topic"/VEVO, categoria Music, link do YouTube Music, ou o lado esquerdo é o canal/artista); na dúvida, título inteiro e o canal como artista.
- **Tamanhos**: trocada na fase 5 pela regra das imagens (veja abaixo).

## Decisões da fase 5

- **Modo escuro**: todas as telas usam só os tokens; nenhuma cor solta. Os Ajustes tinham a barra de título preta no escuro: a janela agora tem título transparente sobre o fundo `barra`, com uma divisória embaixo, como a janela principal. A troca de aparência com o app aberto foi conferida na janela real, pixel a pixel, sem diferença. A janela real passa pelo compositor e sai um pouco mais clara no escuro (#25263C no lugar de #1C1C2E) também quando abre já no escuro; as capturas, desenhadas em sRGB, batem com os tokens exatos.
- **Contraste medido** (WCAG, nos dois modos; o teste `FaseCincoTests` confere): textos principal e secundário, erro, "pronto" e o texto do botão coral passam de 4,5:1 (o secundário fica entre 5,2 e 7,4). O coral `#FF6464` só tinha 2,89:1 sobre branco como contorno, então o anel de foco, a borda da opção marcada e a caixa marcada usam um token novo, `accentStroke` (`#EE5050` no claro, de 3,0 a 3,6:1 sobre janela, barra, campo e destaque; `#FF7A6E` no escuro). O fundo do botão principal continua o gradiente da marca. O "Vazio" dos campos de música passou a usar a tinta secundária cheia (antes 2,9:1). Ficam abaixo de 3:1, por serem decorativos ou reforçados por outro sinal: a borda tracejada da área de soltar, as divisórias, a borda do campo grande sem foco, o trilho da barra de progresso e o fundo do segmento marcado (o estado também vem do peso e da cor do texto).
- **Aumentar contraste**: variantes de alto contraste nos tokens (tinta secundária, divisórias e borda tracejada a 3:1 ou mais, `accentStroke` mais forte) e contorno no segmento marcado. O macOS só entrega a aparência de alto contraste com o ajuste ligado, então as capturas forçam as variantes por um interruptor de depuração. **Reduzir transparência**: o selo de duração, os chips sobre as miniaturas e o aviso de arraste ficam opacos. **Reduzir movimento**: deslocamentos e escalas viram um esmaecimento de 150 ms; as transições usam 150 ou 200 ms.
- **Teclado**: o anel de foco só aparece depois de usar o teclado (um clique o esconde), como `:focus-visible`. Enter e Espaço ativam botões; grupos de escolha recebem um Tab e mudam com as setas, Início e Fim; Esc cancela a leitura do link e limpa a prévia ou o erro (volta ao início), limpa o campo da barra quando ele tem o foco e volta da licença para o Sobre. Colar no campo vazio já lê o link; ⌘V fora de campo continua trocando o link, mas dentro de um campo (título, artista, álbum) cola no campo. As ações que aparecem com o mouse em Baixados também aparecem com o foco do teclado. Atalhos mantidos: ⌘R "Mostrar no Finder" (o mesmo do Finder para "Mostrar na pasta"), ⌥⌘C "Copiar link original" e ⌘⌫ "Tirar da lista". Eles só ficam ativos com um item de Baixados em foco; num campo de texto ficam desativados e a tecla segue para o campo, então não brigam com a edição.
- **VoiceOver**: rótulo, valor, papel e dica em português em todos os controles; linhas de Baixados, da playlist e da fila são uma unidade com ações; menus próprios aparecem como menu; o selo de duração é texto. Anúncios: mudança de tela, link com problema, download pronto ou com falha, playlist terminada (uma vez) e o progresso só em 25, 50 e 75%. `AccessibilityAuditTests` percorre a árvore de acessibilidade em processo, tela por tela (inicial, problema, lendo, erro, prévias de vídeo e música com aviso de espaço, playlist, downloads com grupo, pausado e faixa, Baixados com item ausente, Ajustes e Sobre), e falha se um controle não tiver rótulo, se uma dica repetir o rótulo ou se sobrar texto em inglês. Para ler a árvore do SwiftUI o teste liga `AXEnhancedUserInterface` no próprio app; a API de acessibilidade de fora (`AXUIElement`) respondeu sem pedir permissão, mas não foi usada.
- **Espaço no disco**: o espaço livre desconta o que os downloads em andamento ou pausados no mesmo disco ainda vão gravar (pelo último progresso conhecido; sem tamanho, não entram). Com isso o título vira "Pode não caber no disco" e o texto diz quanto vai para eles. O botão principal pede confirmação ("Baixar mesmo assim" ou "Cancelar") quando há aviso; a dica do VoiceOver avisa antes.
- **Tamanhos**: uma regra só, tirada das imagens 3, 4, 6 e 8, para opções, linhas, totais e progresso: abaixo de 10 uma casa em MB ("4,0 MB") e até duas em GB ("1,7 GB", "1,01 GB"); de 10 a 100 uma casa, sem ",0" ("17,6 MB", "23 MB"); de 100 em diante sem casa ("379 MB"). 999,6 MB vira "1,0 GB", não "1000 MB". 22 casos em `FormattingTests`.
- **Sobre e licenças**: sem nomes de scripts nem somas; nome, versão, licença e origem de cada componente (yt-dlp, ffmpeg e ffprobe, deno, Quicksand) e o texto completo de cada licença na mesma folha (GPLv3, MIT, Unlicense com os componentes do yt-dlp, OFL), em `Ferramentas/licencas/` (veja `Ferramentas/LICENCAS.md`).
- **Ajustes**: as três ferramentas ficam em linhas iguais (nome, versão, estado); "Procurar atualização" saiu do meio delas e foi para baixo, com uma frase que explica para que serve.
- **Textos longos**: títulos cortam com reticências em uma ou duas linhas, títulos sem espaços quebram por caractere, árabe e emoji aparecem na ordem certa, canal ausente some sem deixar "·" sobrando e durações de horas saem como "3:42:07". Numa tela baixa a miniatura (ou a capa) encolhe até 150 pt (226 na capa) antes de a tela rolar, para o botão principal continuar à vista.
- Removido código morto: `MarkdownBlocks`, `Formatting.total`, `Motion.slow`, `Metrics.listSpacing` e um campo sem uso nas preferências.

## Decisões da versão final (fase 5D)

- **Falhas guardadas**: veja "Onde o app guarda as coisas". "Baixar outro" tira da lista só os prontos e cancelados; as falhas ficam até a pessoa tentar de novo ou tirar da lista. Pausar um item com falha guarda o progresso que ele tinha ("Pausado · 243 de 379 MB, 64%").
- **Bloqueio do YouTube** ("Sign in to confirm you're not a bot", HTTP 429): pausa **toda** a fila ativa (avulsos e playlists), não só o grupo do item. Um aviso só no topo de Downloads, "O YouTube pediu uma pausa · Os downloads foram pausados. Espere alguns minutos e continue.", com "Continuar tudo"; o VoiceOver anuncia uma vez. O item que recebeu o bloqueio fica pausado com o progresso, sem "Não baixou".
- **Pasta de destino sumida**: uma pasta escolhida pela pessoa que some durante o download não é recriada. O arquivo pronto fica guardado no item, o erro diz "A pasta “<nome>” sumiu. Escolha outra pasta." e o botão "Escolher outra pasta" (também na linha, no menu de contexto e no VoiceOver) termina o item na pasta nova sem baixar de novo. A pasta padrão (Filmes, Música) pode ser criada.
- **Baixados**: a faixa do topo só aparece com algo em andamento, na fila, pausado ou com falha; um item pronto já está na lista logo abaixo.
- **Rodapé fixo da prévia**: quando a prévia não cabe nem com a miniatura (ou a capa) no mínimo, "Salvar em" e o botão de baixar ficam fixos embaixo, com uma divisória, e o resto rola atrás. Vale para Vídeo e Música; a margem de baixo pode sair da vista antes de o rodapé fixar (o vídeo em tela baixa continua como na fase 5).
- **Versão 1.0.0** (`MARKETING_VERSION`), Release sem `get-task-allow`.

## Pendências e o que precisa de aprovação

- **Fase 5D, precisam de aprovação**: o aviso "O YouTube pediu uma pausa" com "Continuar tudo" no topo de Downloads, pausar a fila inteira no bloqueio, "Escolher outra pasta" e o texto da pasta sumida, a nova dica de "Tirar da lista" num item com falha ("Tira da lista e apaga o que já foi baixado"), "Baixar outro" manter as falhas, o rodapé fixo na prévia e a regra de 30 dias / 5 cópias da fila ilegível.
- **Fase 5D, não testado**: o bloqueio real do YouTube (só simulado: nenhum bloqueio apareceu nos testes reais), uma pasta apagada de verdade durante um download real (só no roteiro simulado e nos testes), o painel de "Escolher outra pasta" clicado à mão (o roteiro escolhe a pasta direto), uma fila ilegível vinda de outra versão do app (só arquivo estragado à mão nos testes) e baixar com o Release: ele não tem o modo de depuração, e baixar exigiria o mouse ou o teclado do usuário. O Release foi conferido abrindo a janela, com CPU em repouso e as ferramentas rodando no ambiente limpo.

- **Fase 5, precisam de aprovação**: o token `accentStroke` (coral um pouco mais escuro nos contornos), as variantes de alto contraste, a confirmação antes de baixar o que pode não caber, a nova posição de "Procurar atualização", o texto dos anúncios do VoiceOver e o Sobre com a lista de componentes.
- **Fase 5, não testado**: VoiceOver de verdade (a árvore foi conferida por código, mas nenhum leitor de tela foi ligado), teclado físico com "Navegação pelo teclado" do sistema ligada (o Tab entre botões depende desse ajuste no macOS), os ajustes reais de Aumentar contraste, Reduzir transparência e Reduzir movimento ligados no sistema (as capturas forçam as variantes), o diálogo de confirmação de espaço desenhado (não sai na captura fora da tela) e qualquer fluxo com o YouTube.

- **Fase 4, precisam de aprovação**: a tela de Ajustes inteira (desenho próprio seguindo o `DESIGN.md`), "Sobre e licenças", o botão de Baixados na barra, a linha "Voltar à prévia", o menu Ir com ⌘1/⌘2/⌘3 e as ações no menu Arquivo, as seções recolhidas com "Mostrar todos", o item ausente, o aviso de espaço e todos os textos novos.
- **Fase 4, não testado**: clique real com o mouse, teclado e VoiceOver completos (o foco, Enter e as ações existem, mas não foram exercidos por um leitor de tela), abrir o arquivo no app padrão e "Mostrar no Finder" de verdade (os testes usam um abridor falso), a instalação real de uma versão nova do yt-dlp (o GitHub respondeu "já atual"; a instalação foi testada no núcleo com um yt-dlp falso, zip e soma conferida) e qualquer fluxo com o YouTube.
- Em playlist de Música, a linha usa a regra conservadora; na hora de baixar o núcleo lê os dados completos do vídeo e as tags podem sair melhores (campo de música ou categoria Music).

- **Fase 3**: `Capturas/fase-3/ponta-a-ponta.sh` rodou até o fim com o app final (veja "Teste real da fase 3"). Ainda não rodaram `DOWNLY_INTEGRACAO=1 swift test --filter Integracao` nem as capturas `-simulado` refeitas com dados reais. Conversão, tags e capa já foram testadas sem rede (`MusicaLocalTests`, com o mesmo `FFmpegJobs.finishMusic`).
- Precisam de aprovação (fase 3): o menu de formato/qualidade da playlist, "Marque o que baixar", o menu ⋯ do grupo, a oferta "Faz parte de uma playlist. Ver a playlist", "Convertido para AAC", o aviso de playlist sem nada baixável e o texto do bloqueio do YouTube.

- Precisam de aprovação: estados de carregando, sem internet, pausado, juntando/convertendo, concluído, a faixa de downloads nas outras telas, "Outras qualidades", "Converte no fim", o alerta de saída, "Pausado quando o Downly fechou" e todos os textos de erro.
- "O YouTube mudou o jeito de entregar este vídeo" agora oferece "Procurar atualização" na própria tela (fase 4).
- Não testado: o caminho "Continuar baixando" do alerta clicado à mão (o roteiro confirma sozinho), sem internet de verdade (só simulado), a conversão de VP9/AV1 e o 4K no app, VoiceOver e teclado completos (etapa 7) e assinatura Developer ID.
- O ícone de música do protótipo (duas notas) não tem equivalente exato nos SF Symbols; está `music.note`. O de Colar está `clipboard`.
