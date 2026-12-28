# DownlyCore

O motor do Downly: lê links do YouTube, monta a prévia e baixa vídeo e música com as ferramentas embutidas (yt-dlp, ffmpeg, ffprobe e deno; veja `app/Ferramentas/README.md`). Swift 6 com concorrência estrita, macOS 15, sem dependências de terceiros. Todos os tipos públicos são `Sendable`.

## Link

```swift
let link = try VideoLink(textoColado)   // throws(DownlyError): .invalidLink
link.kind          // .video, .playlist ou .videoInPlaylist
link.displayText   // "youtube.com/watch?v=…", para mostrar na tela
VideoLink.parse(texto)  // versão sem erro, para habilitar o botão enquanto digita
```

Aceita só `http`/`https` dos domínios `youtube.com`, `www.`, `m.`, `music.` e `youtu.be`, sem usuário, senha ou porta. Texto sem esquema ganha `https://`. A URL que vai para o yt-dlp é sempre a canônica, montada a partir do ID, e entra depois de `--`.

## Prévia

```swift
let downloader = Downloader()   // ferramentas do bundle, parciais em Application Support/Downly/Parciais

switch try await downloader.preview(link) {   // throws(DownlyError), cancelável
case .video(let video):
    video.title; video.channel; video.duration; video.thumbnailURL
    for option in video.videoOptions {        // só qualidades que o vídeo tem, da maior para a menor
        option.label          // "1080p", "4K"
        option.size?.formatted // "52,7 MB"; nil quando não dá para saber
        option.size?.isEstimate // true: mostre como aproximado
        option.needsConversion // 4K em VP9: vai converter para HEVC no fim (mais demorado)
    }
    video.musicOptions          // M4A, MP3 e WAV com tamanho estimado
    video.suggestedMetadata     // título, artista e álbum para a tela de música (editáveis)
    // "Artista - Título" só é dividido com sinal de música (canal "- Topic"/VEVO, categoria Music,
    // link do YouTube Music ou o lado esquerdo igual ao canal/artista); na dúvida, o canal é o artista.
    video.playlist              // link de vídeo dentro de playlist: a playlist fica aqui
case .playlist(let playlist):
    playlist.items              // título, duração e miniatura; `isAvailable == false` e `unavailability`
                                // (.privateVideo, .removed, .membersOnly, .live) nos que não dá para baixar
    playlist.estimatedSize(of: selecionados, choice: .video(.p1080))
}
```

Vídeo usa `--dump-single-json`; playlist usa `--flat-playlist`, que lista rápido mas não traz formatos, por isso o tamanho da playlist é sempre estimado pela duração.

## Baixar pela fila

```swift
let queue = DownloadQueue(engine: downloader, maxConcurrent: 2)

Task {
    for await items in queue.updates() {      // a lista inteira a cada mudança
        for item in items {
            switch item.state {
            case .waiting: break
            case .running(let p):  p.fraction; p.phase.label; p.secondsRemaining
            case .paused(let p):   break  // p é o último progresso, se houver
            case .completed(let r): r.fileURL; r.byteCount
            case .failed(let e):   e.title; e.suggestion
            case .cancelled:       break
            }
        }
    }
}

await queue.enqueue([
    DownloadRequest(link: link, choice: .video(.p1080), destination: pastaDeVideos),
    DownloadRequest(link: link, choice: .music(.m4a, metadados), destination: pastaDeMusicas),
])
await queue.pause(id)        // encerra os processos; os parciais ficam
await queue.resume(id)       // volta para a fila e continua do parcial (também tenta de novo um que falhou)
await queue.resume(id, destination: outraPasta)  // tenta de novo noutra pasta (pasta de destino sumida)
await queue.pause(idComFalha) // um item com falha vira pausado, com o último progresso que teve
await queue.cancel(id)       // encerra e apaga só os parciais deste item
await queue.remove(id)       // tira da lista um item terminado; se falhou, apaga também os parciais
await queue.setMaxConcurrent(3)
await queue.pauseAll()       // por exemplo, antes de o app fechar
```

A ordem é a de entrada; um item novo só começa quando abre vaga. Para guardar a fila entre aberturas, salve `queue.snapshot` (`QueueItem` é `Codable`) e chame `queue.restore(salvos)` ao abrir: o que estava baixando volta como pausado.

Para um download avulso, sem fila: `try await downloader.download(request) { progresso in … }`. Cancelar a `Task` funciona como pausa; `discardPartials(for:)` apaga os parciais.

### Progresso

`DownloadProgress.fraction` vai de 0 a 1 e nunca volta: soma vídeo e áudio (o total cresce quando o áudio aparece, mas a barra não recua) e reserva uma faixa para cada fase: `.preparing`, `.downloading`, `.merging` ("Juntando vídeo e áudio"), `.converting` e `.finishing`. Quando `willConvert` é verdadeiro, a conversão ocupa um trecho maior da barra. `totalIsEstimate` indica que o tamanho total é aproximado.

### O que sai no disco

- Vídeo: MP4 com nome legível tirado do título, sem sobrescrever (`Título (2).mp4`). Até 1080p: H.264 e AAC, sem conversão. Acima: AV1 direto se o chip decodifica AV1 em hardware (M3 em diante), senão HEVC convertido pelo VideoToolbox. Antes de entregar, o arquivo é aberto pelo AVFoundation; se não abrir, é convertido e conferido de novo. `DownloadResult.convertedToHEVC` conta se houve conversão.
- Música: `Artista - Título.m4a`/`.mp3`/`.wav` com título, artista e álbum. Os três levam a capa cortada no quadrado (até 1200 px). No WAV, título, artista, álbum e capa vão num bloco `id3 ` (ID3v2.3, o mesmo que o app Música grava), porque o bloco INFO do ffmpeg chega ao macOS sem álbum e com acentos trocados; o INFO continua lá para outros programas.
- WAV acima de 4 GB (cerca de 6 h 45 min em 16 bits estéreo): o ffmpeg grava com `-rf64 auto`, que vira RF64 só quando passa do limite do cabeçalho RIFF; abaixo disso é RIFF comum com um bloco `JUNK` reservado. Sem isso o ffmpeg deixava o tamanho em `0xFFFFFFFF` e o AVFoundation lia só os primeiros 4 GB (conferido: 23.000 s gravados, 22.369 s lidos; em RF64, 23.000 s). O bloco `id3 ` só é acrescentado se couber: o tamanho é conferido antes de escrever e, se não couber ou se o arquivo já for RF64, o WAV é entregue válido, só com o INFO do ffmpeg, em vez de falhar. M4A copia o AAC original quando existe (`MusicOption.keepsOriginalAudio`; só então o subtítulo é "Som original", senão "Convertido para AAC"); MP3 é codificado a 256 kbps.
- `DownloadResult.fileURL` e `byteCount` são os do arquivo final, lidos do disco.
- Antes de baixar, confere o espaço livre e lança `.noDiskSpace`.
- **Pasta de destino**: só é criada se `DownloadRequest(…, mayCreateDestination: true)` (o app passa `true` só para as pastas padrão, Filmes e Música). Uma pasta escolhida pela pessoa que sumiu no meio do download lança `.destinationMissing(path:)` e não é recriada. Pedidos gravados antes deste campo decodificam com `false`.
- **Arquivo pronto, falta mover**: antes de mover, o `Downloader` grava no `estado.json` do parcial o arquivo pronto (`ReadyFile`: nome, título, duração, qualidade, codecs). Se a entrega falhar (pasta sumida, por exemplo), o próximo `download` do mesmo item só confere o arquivo e move, sem chamar yt-dlp nem ffmpeg.

## Erros

Tudo lança `DownlyError`, com texto pronto para a tela:

```swift
catch let error as DownlyError {
    error.title                 // "Este vídeo é privado"
    error.suggestion            // "Quem publicou restringiu o acesso. Confira o link ou cole outro."
    error.technicalDetail       // trecho da saída do yt-dlp, para "Detalhes"
    error.suggestsUpdatingYtDlp // .siteChanged: oferecer a atualização
    error.isRetryable           // vale oferecer "Tentar de novo" (sem internet, sem espaço, YouTube pediu pausa…)
}
```

Casos: `invalidLink`, `videoUnavailable`, `privateVideo`, `ageRestricted`, `loginRequired`, `regionBlocked`, `liveNotSupported`, `blockedBySite`, `noInternet`, `noDiskSpace`, `destinationMissing(path:)` ("A pasta de destino sumiu", com o arquivo guardado), `toolMissing(tool:)`, `siteChanged(detail:)`, `cancelled`, `unknown(detail:)`.

## Ferramentas e Ajustes

```swift
let locator = ToolLocator()            // bundle + ~/Library/Application Support/Downly
let status = await locator.status()    // nome, caminho, versão (nil se não funciona) e origem
```

Todas as ferramentas são chamadas por caminho absoluto, com ambiente mínimo (PATH só do sistema, `HOME` próprio) e `--ignore-config`, então nada do terminal do usuário interfere. Em testes ou desenvolvimento, aponte para a pasta preparada:

```swift
ToolLocator(embedded: .preparedFolder(URL(filePath: ".../app/Ferramentas/bin")))
```

### Atualizar o yt-dlp

```swift
let updater = YtDlpUpdater(locator: locator)
switch try await updater.update() {          // throws(DownlyError)
case .alreadyCurrent(let version): …
case .updated(let from, let to): …
}
```

Baixa o release oficial do GitHub, confere com o `SHA2-256SUMS`, grava o manifesto, testa `--version` e troca de forma atômica em `Application Support/Downly/yt-dlp/`. O bundle nunca é alterado; se a versão atualizada falhar, a embutida assume.

```
yt-dlp/
  versoes/2026.12.20/            cada versão instalada (yt-dlp_macos e _internal/)
  manifestos/2026.12.20.json     soma SHA-256 de cada arquivo, links internos e pastas
  atual -> versoes/2026.12.20    link trocado de forma atômica (rename), sempre depois do manifesto
```

**Manifesto.** Na instalação, logo depois de a soma do zip bater com o `SHA2-256SUMS` e antes de executar qualquer coisa, o `YtDlpUpdater` soma cada arquivo extraído e grava `manifestos/<versão>.json`. O `ToolLocator` só considera a versão atualizada, e só a executa, se:

- `atual` for o link criado pela atualização (`versoes/<versão>`), e `yt-dlp/`, `versoes/` e `manifestos/` forem pastas de verdade;
- o manifesto existir, for um arquivo comum e for da mesma versão;
- a pasta bater exatamente com ele: nenhum arquivo a mais, a menos ou diferente (conteúdo, tamanho ou permissão de execução), nenhuma pasta a mais e nenhum link cujo caminho real saia da pasta;
- o `--version` responder a versão do manifesto.

Qualquer falha faz a embutida assumir; em Ajustes a atualizada aparece como "sem funcionar" e não é executada nem para perguntar a versão. O caminho usado é o de `versoes/<versão>/`, não o do link. Instalações feitas antes desta regra não têm manifesto: a embutida assume até a próxima atualização.

Para não somar os 47 MB a cada link, a conferência completa fica guardada junto com uma impressão barata da pasta e do manifesto (`lstat` de cada item: inode, tamanho, permissão, data de modificação e de alteração; a de alteração nenhum programa ajusta). Se a impressão mudar em qualquer item, tudo é somado de novo.

**Limite honesto.** Isso pega arquivo corrompido, versão incompleta e troca simples (o caso da revisão 5B: um script plantado em `atual/`). Não protege de um programa com as mesmas permissões do usuário que reescreva a pasta **e** o manifesto juntos: os dois ficam no mesmo lugar, que o usuário (e qualquer programa dele) pode escrever. Também sobra a janela entre a conferência e a execução.

*Proposta para fechar o limite (não implementada).* Assinatura ad hoc sozinha não resolve: qualquer programa do usuário também assina ad hoc, e o `codesign` só sela os Mach-O, não os arquivos de dados do `_internal` que o Python carrega. O que fecha é guardar a referência num lugar que esse programa não escreve: a soma SHA-256 do manifesto num item do Keychain do Downly, conferida antes de aceitar a versão. Isso só é robusto com o Downly assinado por Developer ID (Keychain de proteção de dados com o grupo de acesso do time): com assinatura ad hoc o Keychain identifica o app pelo cdhash, que muda a cada compilação, e a lista de acesso do item não segura nada. Depende também de tirar o `get-task-allow` do Release (revisão 5B, defeito 6), senão outro programa injeta código no próprio Downly.

**Assinatura da release (revisão 5B, defeito 10, fora desta versão por decisão do coordenador).** O `SHA2-256SUMS` vem da mesma release do GitHub que o zip, então a soma protege contra download corrompido, não contra uma release adulterada. A assinatura publicada (`SHA2-256SUMS.sig`) ainda não é conferida; o caminho é embutir a chave pública do yt-dlp no app e conferir a assinatura antes da soma.

`update(onStage:)` avisa as etapas (`.checking`, `.downloading(version:)`, `.verifying(version:)`, `.installing(version:)`) para a tela mostrar o andamento; "já atual" só passa por `.checking`.

## Ciclo de vida do app

```swift
// Ao abrir: encerra ferramentas que ficaram órfãs de uma execução que caiu.
ProcessCleanup.terminateOrphans(inside: ToolLocator().toolFolders)

// applicationWillTerminate: encerra yt-dlp, ffmpeg e deno (com os descendentes): SIGKILL em quem
// sobrar depois de 2 s; volta quando todos morreram (no máximo 4 s).
// Os parciais ficam; restaure a fila na próxima abertura.
ProcessCleanup.terminateAllRunning()
```

**Encerrar a árvore inteira.** O yt-dlp abre ffmpeg e deno. Quando o yt-dlp morre com o SIGTERM, esses filhos passam para o launchd (`ppid` 1), então o pai não serve para achá-los. O `Process` põe cada ferramenta num grupo de processos próprio, que os filhos herdam e que continua valendo depois que a raiz morre. Pausar, cancelar e fechar o app encerram assim:

1. A cada 20 ms a árvore é relida: a raiz, os membros do grupo dela nascidos depois dela, os filhos de quem já é conhecido (mesmo que tenham mudado de grupo) e os já conhecidos que ainda são o mesmo processo.
2. Cada processo é identificado por PID + hora de início. Antes de cada sinal, PID, hora de início e caminho do executável são lidos de novo; se não baterem (PID reaproveitado por outro processo), o sinal não vai.
3. SIGTERM para todos; quem sobrar depois de 3 s (2 s ao fechar o app) leva SIGKILL.
4. `pause`, `cancel` e o cancelamento da `Task` só terminam quando todos morreram, então uma retomada logo em seguida nunca encontra um ffmpeg antigo escrevendo no mesmo arquivo. Um processo preso no kernel que não morre nem com SIGKILL é abandonado 10 s depois.

`terminateAllRunning` também alcança árvores cuja raiz já morreu no meio de uma pausa. A limpeza de órfãos na abertura continua usando `ppid` 1 e o caminho do executável, e encerra cada órfão com o mesmo procedimento.

## Testes

```sh
cd app/DownlyCore
swift test                                  # unitários, com amostras gravadas, sem rede
DOWNLY_INTEGRACAO=1 swift test --filter IntegracaoTests   # rede real, ferramentas de app/Ferramentas/bin
```

`RevisaoFinalTests` cobre a fase 5D: tentar de novo depois de pronto só move, pasta escolhida que sumiu não é recriada (a padrão é), pedido antigo decodifica, a fila troca a pasta, tirar uma falha da lista descarta os parciais e pausar uma falha guarda o progresso.

Os testes de reprodução da revisão 5B (`ReproducoesRevisaoTests`) usam só a API que já existia antes das correções dos defeitos 4, 5 e 7: falham no código antigo e passam no atual.

A integração precisa do `app/Ferramentas/preparar.sh` rodado antes. Baixa só filmes abertos da Blender Foundation e músicas de licença livre, em pasta temporária apagada no fim (uns 700 MB de tráfego, cerca de 2 minutos). Cobre prévia, playlist, erros, 1080p, 4K em AV1 e em HEVC, música com metadados e capa, pausa e retomada, cancelamento, fila com playlist e a atualização do yt-dlp.

Para conferir avisos: `swift build --build-tests -Xswiftc -warnings-as-errors`.
