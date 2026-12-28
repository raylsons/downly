#!/bin/bash
# Reúne o código-fonte que a GPL pede para acompanhar o Downly publicado: ffmpeg/ffprobe 9.1 com as
# bibliotecas ligadas neles, os scripts de build de Martin Riedl, o yt-dlp e o mutagen.
# As versões saem dos próprios scripts de build, no commit usado para o binário embutido.
# Ao trocar o ffmpeg ou o yt-dlp em Ferramentas/manifesto.tsv, atualize as constantes abaixo.
#
# Uso: Distribuicao/baixar-fontes.sh <arquivo.tar de saída>
set -euo pipefail
export LC_ALL=C

SAIDA="${1:?informe o arquivo .tar de saída}"
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CACHE="$AQUI/.cache"

# "ffmpeg update (version 9.1)", 20/11/2026 19:15 +0100; o binário é de 20/11/2026 21:38 +0100.
BUILD_COMMIT=78d7b7d
# Os scripts baixam o x264 de "master": este era o último commit do master na data do binário.
X264_COMMIT=0480cb05fa188d37ae87e8f4fd8f1aea3711f7ee
YTDLP=2026.12.12
YTDLP_SHA=8376e3b29d340851a8e17fe1d061dc78c9e9ff137f0e3bc21581105039acec25
MUTAGEN=1.48.1
MUTAGEN_URL=https://files.pythonhosted.org/packages/df/70/1675da133ea92227da41bf5b24e1c66be597ff736a1533ade41da986852f/mutagen-1.48.1.tar.gz
MUTAGEN_SHA=8f95637ab9f6f305cec6bd1294e197debe207998e3e068596563c74f86b0a173

# Ferramentas de compilação e o que o build do ffmpeg não usa.
FORA=" cmake ninja nasm pkg-config decklink libiconv "

falhar() { echo "ERRO: $*" >&2; exit 1; }
mkdir -p "$CACHE"
T="$(mktemp -d /tmp/downly-fontes.XXXXXX)"
trap 'rm -rf "$T"' EXIT
NOME="$(basename "$SAIDA" .tar)"
D="$T/$NOME"
mkdir -p "$D/ffmpeg" "$D/yt-dlp"

baixar() { # url nome destino
    if [[ ! -s "$CACHE/$2" ]]; then
        curl -fsSL --retry 3 --max-time 600 -o "$CACHE/$2.parte" "$1" || return 1
        mv "$CACHE/$2.parte" "$CACHE/$2"
    fi
    case "$2" in
        *.tar.*) tar -tf "$CACHE/$2" >/dev/null 2>&1 || { rm -f "$CACHE/$2"; return 1; } ;;
    esac
    cp "$CACHE/$2" "$3/$2"
    echo "   $2"
}
conferir() { # arquivo sha
    [[ "$(shasum -a 256 "$1" | cut -d' ' -f1)" == "$2" ]] || falhar "soma diferente em $(basename "$1")"
}

git clone -q https://git.martin-riedl.de/ffmpeg/build-script "$T/bs"
git -C "$T/bs" checkout -q "$BUILD_COMMIT"
git -C "$T/bs" archive --prefix=build-script/ -o "$D/ffmpeg/build-script-$BUILD_COMMIT.tar.gz" HEAD

for s in "$T"/bs/script/build-*.sh; do
    lib="$(basename "$s" .sh)"; lib="${lib#build-}"
    [[ "$FORA" == *" $lib "* ]] && continue
    if [[ "$lib" == x264 ]]; then
        baixar "https://code.videolan.org/videolan/x264/-/archive/$X264_COMMIT/x264-$X264_COMMIT.tar.gz" \
            "x264-$X264_COMMIT.tar.gz" "$D/ffmpeg" || falhar "não baixou x264"
        continue
    fi
    v="$(cat "$T/bs/version/$lib")"
    feito=""
    # Cada script tem um endereço principal e, às vezes, um alternativo.
    while read -r url; do
        url="${url//\$VERSION_WITHOUT_PATCH/${v%.*}}"; url="${url//\$VERSION/$v}"
        ext="$(grep -oE '\.tar\.(gz|xz|bz2)' <<<"$url" | tail -1)"
        if baixar "$url" "$lib-$v$ext" "$D/ffmpeg"; then feito=1; break; fi
    done < <(sed -nE 's/^ *download +(https?:[^ ]+) .*/\1/p' "$s")
    [[ -n "$feito" ]] || falhar "não baixou $lib $v"
done

baixar "https://github.com/yt-dlp/yt-dlp/releases/download/$YTDLP/yt-dlp.tar.gz" "yt-dlp-$YTDLP.tar.gz" "$D/yt-dlp" || falhar "não baixou yt-dlp"
conferir "$D/yt-dlp/yt-dlp-$YTDLP.tar.gz" "$YTDLP_SHA"
baixar "$MUTAGEN_URL" "mutagen-$MUTAGEN.tar.gz" "$D/yt-dlp" || falhar "não baixou mutagen"
conferir "$D/yt-dlp/mutagen-$MUTAGEN.tar.gz" "$MUTAGEN_SHA"

cp "$AQUI/../Ferramentas/licencas/ffmpeg-GPLv3.txt" "$D/GPLv3.txt"
cat >"$D/LEIA-ME.txt" <<TXT
Código-fonte dos componentes GPL que acompanham o Downly

Quem só quer usar o Downly não precisa deste arquivo.

ffmpeg/   ffmpeg e ffprobe 9.1, as bibliotecas ligadas neles e os scripts de build
          (build-script, commit $BUILD_COMMIT, de git.martin-riedl.de/ffmpeg/build-script).
          Os binários foram compilados por Martin Riedl e não foram modificados,
          só assinados de novo. O build original usa o x264 do ramo master, sem
          versão fixa: aqui vai o commit que estava no master naquele dia.
yt-dlp/   yt-dlp $YTDLP e mutagen $MUTAGEN.

Licença do ffmpeg neste build: GNU GPL versão 3 (GPLv3.txt). Cada pacote traz a sua.
TXT
(cd "$D" && find . -type f ! -name SHA256SUMS -print0 | sort -z | xargs -0 shasum -a 256 >SHA256SUMS)
mkdir -p "$(dirname "$SAIDA")"
COPYFILE_DISABLE=1 tar --uid 0 --gid 0 --uname '' --gname '' -cf "$SAIDA" -C "$T" "$NOME"
echo "Pronto: $SAIDA ($(du -h "$SAIDA" | cut -f1 | tr -d ' '))"
