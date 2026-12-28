# Ferramentas embutidas: origem e licenças

O Downly leva quatro executáveis dentro do app. As versões e as somas SHA-256 ficam fixadas em `manifesto.tsv`; o `preparar.sh` só aceita um arquivo se a soma bater com a fixada **e** com a publicada pela fonte. A cópia preparada registra o que entrou em `bin/VERSOES.tsv`, que vai para o bundle como `Contents/Resources/ferramentas-versoes.tsv`.

| Ferramenta | Versão | Origem | Licença |
| --- | --- | --- | --- |
| yt-dlp (`yt-dlp_macos.zip`, variante em pasta) | 2026.12.12 | github.com/yt-dlp/yt-dlp, página de releases | Unlicense (domínio público), com componentes de terceiros abaixo |
| deno (`deno-aarch64-apple-darwin.zip`) | 2.9.9 | github.com/denoland/deno, página de releases | MIT |
| ffmpeg | 9.1 | ffmpeg.martin-riedl.de, build release macOS arm64 | GPL versão 3 (build com `--enable-gpl --enable-version3`) |
| ffprobe | 9.1 | mesma origem e mesmo build do ffmpeg | GPL versão 3 |

Somas SHA-256 dos arquivos baixados:

```
yt-dlp   29148ce37b511c90c7df1972b0c42746b20eef22dfc307224a1364ca3b5e1991  (conferida com SHA2-256SUMS do release)
deno     09a92f9c78ae8f6215631156dd5585f038aa81f9e20d185d6f8a7dcfe925e17f  (conferida com o .sha256sum do release)
ffmpeg   1f66e9a690a7f1c9e60b012379f8869c11818d1797f45b21dbb2f2564ba61ae1  (conferida com o .sha256 publicado ao lado)
ffprobe  6ef2df5f575042923a28537ab37adf936f28bf3e7b85de23a1447ed447ec1dbd  (conferida com o .sha256 publicado ao lado)
```

## O que o preparar.sh muda nos arquivos

Nada no código. Ele refaz os links simbólicos do `Python.framework` que o zip do yt-dlp perde (sem isso, o framework fica com quatro cópias de 16 MB e a assinatura falha), reduz os Mach-O universais do yt-dlp para arm64 com `lipo -thin` e assina tudo ad hoc. A assinatura definitiva acontece no build, pelo `assinar.sh`.

## Por que o ffmpeg vem de Martin Riedl

- O ffmpeg.org não publica binários para macOS; a página de download aponta para o evermeet.cx, que só oferece builds Intel.
- O build de Martin Riedl é release (9.1, não um snapshot do git), arm64 nativo, estático (o `otool -L` mostra só bibliotecas do sistema), tem a soma SHA-256 publicada ao lado de cada arquivo e o script de build é aberto em git.martin-riedl.de/ffmpeg/build-script (link na própria página de download).
- Ele traz o que o Downly usa: `hevc_videotoolbox`, `h264_videotoolbox` e `aac_at` (VideoToolbox e AudioToolbox da Apple), `libdav1d` para AV1, `libmp3lame` para MP3 e decodificador de WebP para capas.
- A soma fixada no manifesto protege contra troca posterior do arquivo no servidor: se mudar, o `preparar.sh` para.

O OpenSSL desse build é estático e não acha os certificados do sistema sozinho. O DownlyCore define `SSL_CERT_FILE=/etc/ssl/cert.pem` no ambiente dos processos.

Bibliotecas ligadas no ffmpeg (do `ffmpeg -buildconf`): libx264, libx265, libaom, libdav1d, librav1e, libsvtav1, libvpx, libvvenc, libopenh264, libopenjpeg, libwebp, libmp3lame, libopus, libvorbis, libtheora, libass, libfreetype, fontconfig, libharfbuzz, libbluray, libsnappy, libsrt, libvmaf, libklvanc, libzimg, libzvbi, libxml2 e OpenSSL. Por causa de libx264 e libx265, o binário só pode ser distribuído sob a GPL.

## Obrigações ao distribuir o app

- **GPLv3 (ffmpeg e ffprobe).** Quem distribui o Downly precisa oferecer o código-fonte correspondente desses binários: o tarball do FFmpeg 9.1 (ffmpeg.org/releases), as fontes das bibliotecas da lista acima nas versões usadas e os scripts de build de Martin Riedl. O jeito mais simples é guardar uma cópia desse conjunto junto de cada versão publicada e citar onde obtê-la na tela "Sobre" ou num arquivo de avisos. O ffmpeg roda como processo separado; o código do Downly não é ligado a ele.
- **MIT (deno) e Unlicense (yt-dlp).** Manter o aviso de copyright e a licença do deno no app.
- **Componentes dentro do yt-dlp.** O arquivo `bin/yt-dlp/_internal/THIRD_PARTY_LICENSES.txt` vai dentro do bundle e traz os textos de todas as licenças. Nos builds de macOS entram: Python (PSF-2.0), bzip2, libffi (MIT), OpenSSL 3 (Apache-2.0), SQLite (domínio público), liblzma (0BSD), mpdecimal (BSD-2-Clause), zlib, Expat (MIT), ncurses, curl-impersonate, curl, BoringSSL, c-ares, nghttp2/ngtcp2/nghttp3, zstd, brotli (MIT), curl_cffi, cffi, pycparser, mutagen (GPL-2.0-or-later), PyCryptodome (domínio público e BSD-2-Clause), certifi (MPL-2.0), requests (Apache-2.0), charset-normalizer (MIT), idna (BSD-3-Clause), urllib3 (MIT), websockets (BSD-3-Clause), meriyah e astring. Os mantenedores do yt-dlp se comprometem a fornecer o código-fonte desses componentes (maintainers@yt-dlp.org).

## Textos de licença dentro do app

Ajustes → "Sobre e licenças" lista cada componente com nome, versão (lida do `ferramentas-versoes.tsv` do bundle e, para a fonte, do próprio arquivo), licença e origem, e abre o texto completo de cada licença na mesma folha. Os textos vão para `Contents/Resources/` a partir de `Ferramentas/licencas/`:

| Arquivo | Texto | De onde veio |
| --- | --- | --- |
| `ffmpeg-GPLv3.txt` | GNU GPL versão 3, completa | cópia local (`/opt/homebrew/Cellar/ffmpeg/8.1/…/COPYING.GPLv3`), igual ao texto canônico da FSF (SHA-256 `8ceb4b9e…`) |
| `deno-MIT.txt` | MIT, com o aviso de copyright do deno | cópia local do pacote do deno |
| `yt-dlp-Unlicense.txt` | Unlicense | cópia local do pacote do yt-dlp |
| `THIRD_PARTY_LICENSES.txt` | licenças dos componentes do yt-dlp | dentro de `bin/yt-dlp/_internal/`, já no bundle |
| `OFL.txt` | SIL Open Font License 1.1 (Quicksand) | `fontes/`, já no bundle |

Nenhum desses arquivos foi baixado nesta etapa. O código-fonte exigido pela GPL é reunido por `Distribuicao/baixar-fontes.sh` (chamado pelo `gerar-dmg.sh`) e deve ser publicado junto do `.dmg`; a tela "Sobre" e o "Como abrir" do DMG dizem onde ele está.

## Versão atualizada do yt-dlp

A atualização própria baixa o mesmo `yt-dlp_macos.zip` do release mais recente do GitHub, confere com o `SHA2-256SUMS` do mesmo release e guarda em `~/Library/Application Support/Downly/yt-dlp/`. As licenças são as mesmas da versão embutida.
