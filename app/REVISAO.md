# Revisão independente (fase 5B)

Data: 16/12/2026, 21:20 a 21:35. Feita sobre uma cópia de `app/` tirada às 21:20 (sem `.build` e `DerivedData`), em `/tmp/downly-5b.JnMf/app`. O agente 5A estava editando `app/Downly` ao mesmo tempo, então **os números de linha valem para essa cópia** e podem ter andado no projeto. Nenhum código do projeto foi alterado; os testes de reprodução foram escritos só na cópia e estão guardados em `/tmp/downly-5b.JnMf/capturas/reproducoes/`.

Compilação na cópia: Debug e Release com `xcodebuild` (`BUILD SUCCEEDED` nos dois). `codesign --verify --deep --strict` passou no Debug e na cópia do Release.

## Parte 1: testes reais

O YouTube respondeu a todos os pedidos; nenhum sinal de bloqueio. Pedidos feitos, espaçados: 1 música, 1 playlist e 6 itens dela, 1 prévia de oferta, 3 prévias + 2 downloads do 4K, 1 download VP9 para HEVC, 3 prévias + 2 downloads de 1080p. Sem cookies nem contas. Tudo gravado em pastas temporárias minhas, com `-DownlySupportDirectory` próprio (Debug) ou pasta pessoal redirecionada (Release).

### 1. `Capturas/fase-3/ponta-a-ponta.sh` (Debug): passou

```
== musica      ok: True falhas: []   ferramentas vivas: 0
== playlist    ok: True falhas: []   ferramentas vivas: 0
== reabrir     ok: True falhas: []   ferramentas vivas: 0
== oferta      ok: True falhas: []   ferramentas vivas: 0
-- parciais no fim: (nenhum)   -- fila.json no fim: não existe   -- ferramentas vivas no fim: nenhuma
saida 0
```

- Playlist *Blender Open Movies*: 18 itens, 3 baixados em Música, o 2º falhou de propósito (`-DownlyFailNth 2`) e voltou com "Tentar de novo"; saiu no meio de outros 3 com 2 processos filhos vivos; ao reabrir voltaram como `paused*` agrupados e terminaram. Sem processo filho no fim.
- Conferência minha, independente do roteiro, lendo os arquivos por AVFoundation (`AVURLAsset`, `commonMetadata`):

```
Kevin MacLeod - Macacos Girando.m4a: tocavel=true dur=125.0 title=Macacos Girando artist=Kevin MacLeod albumName=Coletânea Downly capa 720x720
Kevin MacLeod - Macacos Girando.mp3: tocavel=true dur=125.0 title=Macacos Girando artist=Kevin MacLeod albumName=Coletânea Downly capa 720x720
Kevin MacLeod - Macacos Girando.wav: tocavel=true dur=125.0 title=Macacos Girando artist=Kevin MacLeod albumName=Coletânea Downly capa 720x720
Blender - Caminandes 3 - Llamigos.m4a: tocavel=true dur=150.1 title=Caminandes 3: Llamigos artist=Blender albumName=- capa 720x720
Blender Studio - Coffee Run - Blender Open Movie.m4a: tocavel=true dur=184.6 title=Coffee Run - Blender Open Movie artist=Blender Studio albumName=- capa 720x720
(+ 4 itens da playlist, todos tocáveis, com capa 720x720)
```

M4A copiado sem reconverter (`semReconverter: true`, 128 kbps AAC); MP3 256 kbps; WAV com o bloco `id3 ` lido certo, acentos inclusos.

### 2. 4K pelo app (Debug, roteiro `ponta-a-ponta`, *The Daily Dweebs*, 60 s): passou

```
prévia: 8K 64,1 MB, 4K 20,8 MB, 1440p 10,8 MB, 1080p 10,3 MB, ...   em destaque: 4K, 1080p, 720p
baixando: 38% "8,4 de ≈ 20,8 MB · falta 1 segundo"
pausado: 8.387.584 bytes, parciais [midia.f401.mp4.part, estado.json, info.json], processos filhos 0
continuou: primeiros bytes 8.388.608 (aproveitou o parcial)
juntando: "Juntando vídeo e áudio…" 96%
concluído: av01 3840x2160, 60,02 s, áudio AAC, AVFoundation playable=true, parciais apagados, registro com miniatura
cancelado (segundo download): parciais apagados, processos filhos 0
```

Conferência independente: `ffprobe` → `av1 Main av01 3840x2160` + `aac LC mp4a`; AVFoundation `tocavel=true`. Este Mac decodifica AV1 em hardware, então não houve conversão.

**Conversão para HEVC** (caso curto, o mesmo vídeo forçando "sem AV1"): `DOWNLY_INTEGRACAO=1 swift test --filter quatroKHEVC` na cópia:

```
✔ Test "4K sem AV1 em hardware: converte para HEVC (VideoToolbox) e abre no QuickTime" passed after 18.498 seconds.
```

O teste confere `hvc1`, `opensInQuickTime`, áudio e progresso de conversão acima de 50%. Foi pelo núcleo, não pela janela do app.

### 3. Release copiado e aberto com ambiente limpo: abriu, mas o download não foi feito

- Cópia do Release em `/tmp/.../rel/Downly.app` com o identificador trocado para `com.downly.app.revisao5b` e reassinada ad hoc, para não ler nem gravar as preferências reais (`com.downly.app`). Aberta com `env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME=<temp> CFFIXED_USER_HOME=<temp> open -g -n`. Ambiente do processo conferido: `PATH=/usr/bin:/bin:/usr/sbin:/sbin`, sem `HOMEBREW_*`. `~/Library/Application Support/Downly` real não existe antes nem depois.
- Janela capturada (só a do Downly, `screencapture -l`): `capturas/release/release-inicio.png`, tela `1-colar-link` em modo escuro, correta.
- Em repouso: `top` 4 amostras de 5 s → CPU 0,0%, 31 MB, 3 a 4 threads, 9 despertares por segundo.
- Limpeza de órfãos com a instância real: um `ffmpeg` do bundle Release órfão (ppid 1) foi encerrado ao abrir; um órfão do bundle Debug, de outra pasta, foi poupado. Correto.
- Ferramentas do bundle Release no mesmo ambiente limpo: `yt-dlp 2026.12.12`, `ffmpeg 9.1`, `ffprobe 9.1`, `deno 2.9.9`; `otool -L` sem nenhuma referência a `/opt/homebrew`.
- **O que faltou**: baixar um item com o Release. Os roteiros só existem em DEBUG e o app não tem esquema de URL, serviço nem outra entrada sem mouse ou teclado. Para isso precisaria clicar na janela, o que não fiz.

### Medidas durante download (Debug, Caminandes 2 1080p, 55 MB)

`ps -o %cpu` a cada segundo: o app ficou entre 0,1% e 34%, com picos nos momentos em que o roteiro desenha as capturas 2x; ferramentas somadas até 55%. O download inteiro levou poucos segundos, então não houve regime estável para medir a CPU do app só com a barra andando. Arquivo: `capturas/relatorios/1080p-cpu.txt`.

### Suítes existentes, na cópia

- Núcleo, `swift test`: `Test run with 74 tests in 16 suites passed`.
- App, `xcodebuild test` (Debug): `Test run with 77 tests in 12 suites passed`.

## Parte 2: defeitos

Ordem: o que perde dado ou o usuário sente primeiro. "Confirmado" = reproduzido por teste ou execução; "Suspeita" = só leitura de código.

### Alta

**1. Download que falhou some ao reabrir o app, e o que já tinha sido baixado é apagado.** Confirmado.
- `Downly/App/AppModel.swift:936` grava em `fila.json` só `!state.isFinished`, e `.failed` conta como terminado. `AppModel.swift:206` (`default: continue`) também descartaria. `AppModel.swift:212` apaga na abertura toda pasta de `Parciais/` que não esteja na fila guardada.
- Cenário: vídeo de 4 GB baixado e convertido para um HD externo; o disco é ejetado antes da cópia final. `FileNaming.moveWithoutOverwriting` não consegue criar a pasta em `/Volumes` (sem permissão), o item fica "com falha" e o MP4 pronto continua em `Parciais/<id>/`. A pessoa fecha o Downly. Na abertura seguinte o item não aparece e a pasta com o arquivo pronto é apagada. O mesmo vale para qualquer falha no meio (sem internet, "O YouTube pediu uma pausa") e para o item que falhou dentro de uma playlist: ao reabrir, o grupo volta sem ele, sem aviso.
- Evidência (teste A1 na cópia, `reproducoes/Revisao5BModeloTests.swift`):
  ```
  A1: fila.json tem 0 itens
  A1: ao reabrir, downloads = 0, parcial existe = false
  ```
- Correção: guardar também os `.failed` em `fila.json` (com o erro) e restaurá-los como falha com "Tentar de novo"; na limpeza de órfãos, manter as pastas desses itens.

### Média

**2. `fila.json` que não decodifica apaga os parciais de todos os downloads.** Confirmado.
- `Downly/Storage/PendingDownloads.swift:49` devolve `[]` em qualquer erro de decodificação; `AppModel.swift:212` então apaga todas as pastas de `Parciais/`. O arquivo é regravado em seguida, sem cópia.
- Cenário realista: uma versão futura muda um tipo `Codable` da fila (`DownloadProgress`, um caso novo de `DownlyError`) ou a pessoa volta a uma versão anterior. Na primeira abertura todos os downloads pausados somem e os parciais vão junto.
- Evidência (teste A2): `A2: parcial existe depois de abrir com fila.json ilegível = false`.
- Correção: decodificar item a item (como `DownloadLibrary` já faz), guardar cópia do arquivo ilegível e, se não deu para ler, não apagar nenhum parcial nessa abertura.

**3. Miniaturas em tamanho cheio ficam na memória para sempre, e a conversão para JPEG roda no ator principal.** Confirmado.
- `Downly/Storage/ThumbnailStore.swift:143-148` (`images` e `data` nunca são podados) e `:151-166` (`tiffRepresentation` + JPEG no `@MainActor`); chamado por `AppModel.swift:955` a cada item concluído.
- Cenário: baixar uma playlist de 300 vídeos ou uma sessão longa de vídeos avulsos; cada concluído deixa a miniatura decodificada no cache.
- Evidência (teste M1, miniaturas 1280×720 como as de vídeo avulso): `300 concluídos → 300 imagens guardadas; memória 178 → 1065 MB; 2.8 ms por item no ator principal`. Itens de playlist usam miniatura de 336×188, cerca de 14 vezes menor, mas a conta cresce igual com a quantidade.
- Correção: na gravação do registro, reduzir a miniatura por ImageIO fora do ator principal, direto dos bytes, sem passar pelo `images`; pôr limite e remoção no `images`/`data` como já existe no `smallImages`. `data` não é lido em lugar nenhum.

**4. Qualquer executável em `Application Support/Downly/yt-dlp/atual/` que diga ter versão maior vira o yt-dlp em uso.** Confirmado.
- `DownlyCore/Sources/DownlyCore/Tools.swift:138-145`: escolhe o mais novo que responde a `--version`, sem conferir assinatura nem soma do que está instalado.
- Cenário: outro programa do mesmo usuário grava ali um script que responde `2099.01.01`. O Downly passa a executá-lo a cada link, como processo filho seu: ele herda as permissões de privacidade (TCC) dadas ao Downly e persiste entre aberturas. A versão adulterada também tira a embutida do uso.
- Evidência (teste R2): `escolhido .../yt-dlp/atual/yt-dlp_macos versão 2099.01.01 origem updated`.
- Correção: ao instalar, gravar a soma SHA-256 conferida (em lugar que só o app escreva, ou junto do link `atual`) e conferir antes de cada uso; ou reassinar a versão baixada com a identidade do app e exigir `codesign --verify` com o mesmo requisito; em qualquer falha, cair para a embutida.

**5. Neto que ignora SIGTERM e é adotado pelo launchd nunca leva SIGKILL.** Confirmado.
- `DownlyCore/Sources/DownlyCore/ProcessRunner.swift:285-287` (`Entry` compara `ppid`), `:342-344` (`killSurvivors` só mata quem é "igual") e `:335` (`terminateAndWait` acha que ele morreu). Quando o yt-dlp morre com o SIGTERM, o ffmpeg ou deno filho dele passa a ter `ppid = 1`, deixa de ser "o mesmo processo" e escapa do SIGKILL.
- Cenário: pausar ou sair durante "Juntando vídeo e áudio" de um arquivo grande. O ffmpeg do yt-dlp trata o SIGTERM terminando de escrever o arquivo (com `+faststart`, regrava o arquivo inteiro), sozinho, depois que o app já marcou "Pausado". Se a pessoa continuar logo, um novo yt-dlp junta no mesmo `midia.temp.mp4`; se cancelar, a pasta é apagada com ele escrevendo. Ao sair, o órfão segue rodando até a próxima abertura.
- Evidência (teste R1, árvore `sh` → filho com `trap '' TERM`): `neto 75712 vivo depois de 5 s: true, ppid agora: 1`.
- Correção: identificar o processo por PID + hora de início (sem o `ppid`) e, antes do SIGKILL, conferir também o caminho do executável (`proc_pidpath`); ou pôr cada ferramenta num grupo de processos próprio (`posix_spawn` com `POSIX_SPAWN_SETPGROUP`) e mandar o sinal ao grupo.

**6. O Release sai com `com.apple.security.get-task-allow = true`.** Confirmado.
- `project.yml:58` assina ad hoc ("Sign to Run Locally") também no Release, e o Xcode injeta o entitlement de depuração.
- Evidência: `codesign -d --entitlements - Release/Downly.app` → `[Key] com.apple.security.get-task-allow [Value] [Bool] true`.
- Efeito: qualquer processo do usuário pode pegar a porta de tarefa do Downly e injetar código, herdando as permissões dele; a notarização recusa esse entitlement, então a distribuição fora da loja não passa como está.
- Correção: `CODE_SIGN_INJECT_BASE_ENTITLEMENTS: NO` na configuração Release (e assinatura Developer ID quando a distribuição for decidida).

### Baixa

**7. WAV que passa de 4 GB falha no fim, depois de converter tudo.** Suspeita (leitura de código).
- `DownlyCore/Sources/DownlyCore/WAVTags.swift:27-36`: grava o byte de alinhamento e só depois lança `tooLarge`, e o erro derruba o download inteiro (vira `unknown`).
- Cenário: áudio de mais de 6 h 45 min (sons para dormir, transmissões longas) em WAV de 16 bits estéreo.
- Correção: conferir o tamanho antes de escrever; acima do limite, entregar o WAV sem o bloco `id3 ` (ou usar RF64) em vez de falhar.

**8. "O YouTube pediu uma pausa" só pausa o grupo da playlist.** Suspeita.
- `Downly/App/AppModel.swift:894-907`: downloads avulsos e outras playlists continuam pedindo ao YouTube, o que a própria mensagem diz prolongar o bloqueio.
- Correção: pausar toda a fila ativa quando chega `.blockedByYouTube`.

**9. Pasta de destino apagada durante o download é recriada sem aviso.** Suspeita.
- `DownlyCore/Sources/DownlyCore/Files.swift:27` (`createDirectory(..., withIntermediateDirectories: true)`). Se a pessoa apagou ou renomeou a pasta enquanto baixava, o arquivo aparece numa pasta recriada com o nome antigo. Em disco externo removido, cai no defeito 1.
- Correção: só criar a pasta se ela for a padrão (Filmes/Música); senão falhar com erro próprio ("A pasta X sumiu") e manter o arquivo no item para "Escolher outra pasta".

**10. A atualização do yt-dlp confere a soma publicada no mesmo lugar do arquivo.** Suspeita.
- `DownlyCore/Sources/DownlyCore/YtDlpUpdater.swift:84-93`: `SHA2-256SUMS` e o zip vêm da mesma release do GitHub; a assinatura publicada (`SHA2-256SUMS.sig`) não é conferida. Protege contra download corrompido, não contra release adulterada. Troca atômica (`rename` do link) e teste com `--version` antes de ativar estão corretos.
- Correção: conferir a assinatura com a chave pública do yt-dlp embutida no app.

**11. Os testes e os roteiros de depuração escrevem nas preferências reais do usuário.** Confirmado.
- `DownlyTests/Support/FakeCore.swift:195-208`: `TemporaryDefaults` apaga o domínio e o `.plist`, mas o `cfprefsd` regrava o arquivo vazio depois. Em `~/Library/Preferences/` ficaram 10 arquivos `downly-testes-<uuid>.plist` vazios (21:23 e 21:30; não dá para separar os meus dos do 5A, então não apaguei nenhum).
- Os roteiros com `-DownlySupportDirectory` e o app que hospeda os testes ainda gravam `NSWindow Frame main` no domínio real `com.downly.app` (mudou de `510 369 560 395` para `510 380 560 384` durante esta revisão), porque só os ajustes do app vão para a suite de depuração.
- Correção: nos testes, usar `UserDefaults(suiteName:)` com um domínio fixo e limpar só as chaves (`removeObject`), ou um `UserDefaults` em memória; no modo de depuração, desligar o autosave da janela (`setFrameAutosaveName("")`) quando houver pasta de suporte própria.

### Descartados (não se sustentaram)

- Disco cheio na cópia entre volumes deixando `.downly-<uuid>` na pasta do usuário: reproduzido com imagem de disco de 30 MB e arquivo de 60 MB; o `copyItem` confere o espaço antes, não sobra nada e o erro vira `noDiskSpace` (teste D1).
- Cancelar logo depois de pedir o download: o item sai da lista e o núcleo encerra (teste A4).
- "Continuar" logo depois de "Pausar" é ignorado (teste A3 confirma no modelo), mas a tela só mostra "Continuar" depois que o item vira pausado, então a pessoa não chega lá.
- Injeção de argumentos e hosts parecidos: o link é revalidado e reconstruído a partir dos IDs (`YouTubeLink.swift:85-142`), vai depois de `--`, e o download usa `--load-info-json`. `list=--exec` passa na validação, mas fica dentro da URL; inofensivo.
- Nomes de arquivo: `../../etc/passwd` → `-..-etc-passwd`, `a:b/c` → `a -b-c`, 100 emojis cortados em 180 bytes sem quebrar caractere, RLO e NUL viram espaço (teste R3).
- Limpezas que poderiam apagar o que não é do app: `removeOrphanPartials` só toca pastas com nome de UUID dentro de `Parciais/`; `prune` só nomes de versão válidos em `versoes/`; "Tirar da lista" só miniaturas dentro de `Baixados/Miniaturas`.
- Código de DEBUG no Release: nenhuma das opções `-Downly*` aparece no binário (`strings`); o Release abre direto em `RootView`.
- Consulta de espaço livre a cada desenho da prévia: 42 ms na primeira chamada, 0,1 ms nas seguintes.

## Observação de produto (não é defeito)

O 4K deste Mac sai em AV1 (`av01`), porque o chip decodifica AV1. Abre no QuickTime aqui, como pede o `CLAUDE.md`, mas não abre em Macs M1/M2/Intel nem em vários aparelhos. Se a pessoa leva os arquivos para outros aparelhos, talvez prefira HEVC sempre acima de 1080p. Fica para o usuário decidir.

## Não testado

- Download pela instância Release (sem roteiro em Release e sem clicar na janela).
- Pausar exatamente durante a junção ou a conversão com o YouTube real (a junção do teste durou menos de 1 s); o defeito 5 foi reproduzido com uma árvore de processos montada.
- Disco externo removido de verdade; disco cheio no meio do download do yt-dlp.
- CPU do app em regime estável com download longo; memória com playlist grande real (só o teste M1).
- Teclado e VoiceOver.

## Arquivos

Em `/tmp/downly-5b.JnMf/capturas/` (fora do projeto; mídias baixadas e builds apagados):
- `fase3-real/`, `4k-real/`, `1080p-real/`: capturas dos roteiros com dados reais, em claro e escuro.
- `release/release-inicio.png`: janela do Release aberta com ambiente limpo.
- `relatorios/`: JSON dos roteiros, `fase3.log`, `hevc.log`, `core-test.log`, `app-testes.txt`, `1080p-cpu.txt`.
- `reproducoes/`: os testes R1 a R3, A1 a A4, M1 e D1. Para rodar, copie para `DownlyCore/Tests/DownlyCoreTests/` ou `DownlyTests/` de uma cópia e gere o projeto de novo.
