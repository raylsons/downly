#!/bin/bash
# Prepara as ferramentas embutidas no Downly (yt-dlp, deno, ffmpeg e ffprobe).
#
# Baixa as versões fixadas em manifesto.tsv, confere o SHA-256 contra a soma fixada
# e contra a soma publicada pela fonte, extrai, deixa só arm64, confere com otool -L
# que só há dependências do sistema, testa cada ferramenta sem PATH do Homebrew e
# troca app/Ferramentas/bin/ de uma vez só.
#
# Pode rodar quantas vezes quiser: os arquivos já conferidos ficam em .cache/.
# Uso: ./preparar.sh [--sem-cache]
set -euo pipefail
export LC_ALL=C
export PATH=/usr/bin:/bin:/usr/sbin:/sbin

AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MANIFESTO="$AQUI/manifesto.tsv"
CACHE="$AQUI/.cache"
DESTINO="$AQUI/bin"

usar_cache=1
[[ "${1:-}" == "--sem-cache" ]] && usar_cache=0

mkdir -p "$CACHE"
TRABALHO="$(mktemp -d "$AQUI/.preparando.XXXXXX")"
trap 'rm -rf "$TRABALHO"' EXIT

falhar() { echo "ERRO: $*" >&2; exit 1; }
info() { echo "• $*"; }
sha256() { shasum -a 256 "$1" | awk '{print $1}'; }

baixar() { # url destino
    curl -fL --proto '=https' --tlsv1.2 --retry 3 --silent --show-error -o "$2" "$1"
}

# Lê a soma publicada pela fonte para um arquivo. Aceita "soma  nome" e "soma *nome".
soma_publicada() { # url nome_do_arquivo
    local pasta arquivo
    pasta="$(mktemp -d "$TRABALHO/soma.XXXXXX")"
    arquivo="$pasta/somas"
    baixar "$1" "$arquivo"
    awk -v alvo="$2" '{ n = $2; sub(/^\*/, "", n); if (n == alvo) { print tolower($1); exit } }' "$arquivo"
}

eh_macho() { [[ "$(file -b "$1")" == Mach-O* ]]; }

# O zip oficial do yt-dlp perde os links simbólicos do Python.framework: a mesma biblioteca
# aparece quatro vezes e o framework fica num formato que o codesign recusa. Refaz os links
# do jeito que o PyInstaller cria, só quando as cópias são idênticas.
substituir_por_link() { # alvo_relativo caminho
    local alvo="$1" caminho="$2" real
    [[ -L "$caminho" || ! -e "$caminho" ]] && return 0
    real="$(cd "$(dirname "$caminho")" && cd "$(dirname "$alvo")" && pwd)/$(basename "$alvo")"
    if [[ -d "$caminho" ]]; then
        diff -rq "$caminho" "$real" >/dev/null || falhar "$caminho difere de $alvo"
        rm -rf "$caminho"
    else
        cmp -s "$caminho" "$real" || falhar "$caminho difere de $alvo"
        rm -f "$caminho"
    fi
    ln -s "$alvo" "$caminho"
}

refazer_links_python() { # pasta _internal
    local interno="$1" fw versao
    fw="$interno/Python.framework"
    [[ -d "$fw/Versions" ]] || return 0
    versao="$(find "$fw/Versions" -mindepth 1 -maxdepth 1 -type d ! -name Current -exec basename {} \; | sort | tail -1)"
    [[ -n "$versao" ]] || falhar "Python.framework sem versão"
    substituir_por_link "$versao" "$fw/Versions/Current"
    substituir_por_link "Versions/Current/Python" "$fw/Python"
    substituir_por_link "Versions/Current/Resources" "$fw/Resources"
    substituir_por_link "Python.framework/Versions/$versao/Python" "$interno/Python"
}

# --- 1. Download e conferência -------------------------------------------------
declare -a NOMES=()
while IFS=$'\t' read -r nome versao arquivo url soma url_soma; do
    [[ -z "$nome" || "$nome" == \#* ]] && continue
    NOMES+=("$nome")
    guardado="$CACHE/$nome-$versao-$arquivo"

    if [[ $usar_cache -eq 1 && -f "$guardado" && "$(sha256 "$guardado")" == "$soma" ]]; then
        info "$nome $versao: já conferido em .cache"
    else
        info "$nome $versao: baixando $url"
        pasta="$(mktemp -d "$TRABALHO/baixado.XXXXXX")"   # cada download numa pasta própria e vazia
        baixar "$url" "$pasta/$arquivo"
        obtida="$(sha256 "$pasta/$arquivo")"
        [[ "$obtida" == "$soma" ]] || falhar "$nome: SHA-256 $obtida não bate com o manifesto ($soma)"
        publicada="$(soma_publicada "$url_soma" "$arquivo")"
        [[ -n "$publicada" ]] || falhar "$nome: a soma publicada em $url_soma não cita $arquivo"
        [[ "$publicada" == "$soma" ]] || falhar "$nome: soma publicada ($publicada) difere do manifesto ($soma)"
        mv -f "$pasta/$arquivo" "$guardado"
        info "$nome: SHA-256 conferido ($soma)"
    fi
    printf '%s\t%s\t%s\n' "$nome" "$versao" "$soma" >> "$TRABALHO/versoes.tsv"
done < "$MANIFESTO"

# --- 2. Extração ---------------------------------------------------------------
NOVO="$TRABALHO/bin"
mkdir -p "$NOVO"
while IFS=$'\t' read -r nome versao _soma; do
    arquivo="$(awk -F'\t' -v n="$nome" '$1 == n { print $3 }' "$MANIFESTO")"
    extraido="$(mktemp -d "$TRABALHO/extraido.XXXXXX")"
    ditto -x -k "$CACHE/$nome-$versao-$arquivo" "$extraido"
    case "$nome" in
        yt-dlp)
            # Variante em pasta: o executável yt-dlp_macos ao lado de _internal/.
            exe="$(find "$extraido" -type f -name yt-dlp_macos -perm -u+x | head -1)"
            [[ -n "$exe" ]] || falhar "yt-dlp_macos não encontrado no zip"
            [[ -d "$(dirname "$exe")/_internal" ]] || falhar "yt-dlp: pasta _internal não encontrada"
            ditto "$(dirname "$exe")" "$NOVO/yt-dlp"
            refazer_links_python "$NOVO/yt-dlp/_internal"
            ;;
        *)
            exe="$(find "$extraido" -type f -name "$nome" | head -1)"
            [[ -n "$exe" ]] || falhar "$nome não encontrado no zip"
            ditto "$exe" "$NOVO/$nome"
            chmod 755 "$NOVO/$nome"
            ;;
    esac
done < "$TRABALHO/versoes.tsv"

xattr -cr "$NOVO"
chmod -R u+rwX,go+rX,go-w "$NOVO"

# --- 3. Só arm64 e assinatura local ad hoc --------------------------------------
# Binários universais viram arm64. Quem foi alterado ganha assinatura ad hoc para rodar
# nos testes; a assinatura definitiva acontece no build (assinar.sh).
while IFS= read -r -d '' f; do
    eh_macho "$f" || continue
    archs="$(lipo -archs "$f" 2>/dev/null || true)"
    [[ " $archs " == *" arm64 "* ]] || falhar "$f não tem arm64 ($archs)"
    if [[ "$archs" != "arm64" ]]; then
        lipo -thin arm64 "$f" -output "$f.arm64"
        mv -f "$f.arm64" "$f"
    fi
    # Binário dentro de um .framework é assinado pelo framework, logo abaixo.
    [[ "$f" == *.framework/* ]] && continue
    codesign --verify "$f" 2>/dev/null || codesign --force --sign - --timestamp=none "$f"
done < <(find "$NOVO" -type f -print0)
while IFS= read -r -d '' versao; do
    codesign --force --sign - --timestamp=none "$versao"
done < <(find "$NOVO" -path '*.framework/Versions/*' -type d -prune ! -name Current -print0 2>/dev/null || true)

# --- 4. Só dependências do sistema (otool -L) ----------------------------------
resolver() { # caminho_da_dependencia arquivo_que_carrega executavel_principal
    local dep="$1" dono="$2" exe="$3" rp
    case "$dep" in
        /usr/lib/*|/System/Library/*) echo "sistema"; return ;;
        @loader_path/*) [[ -e "$(dirname "$dono")/${dep#@loader_path/}" ]] && echo "interna" && return ;;
        @executable_path/*) [[ -e "$(dirname "$exe")/${dep#@executable_path/}" ]] && echo "interna" && return ;;
        @rpath/*)
            while IFS= read -r rp; do
                rp="${rp/@loader_path/$(dirname "$dono")}"
                rp="${rp/@executable_path/$(dirname "$exe")}"
                [[ -e "$rp/${dep#@rpath/}" ]] && echo "interna" && return
            done < <(otool -l "$dono" | awk '/cmd LC_RPATH/ { getline; getline; print $2 }')
            ;;
    esac
    echo "externa"
}

problemas=0
total=0
while IFS= read -r -d '' f; do
    eh_macho "$f" || continue
    total=$((total + 1))
    case "$f" in "$NOVO"/yt-dlp/*) exe="$NOVO/yt-dlp/yt-dlp_macos" ;; *) exe="$f" ;; esac
    # otool -L lista primeiro o próprio nome (LC_ID_DYLIB) das bibliotecas: ignora.
    id="$(otool -D "$f" | tail -n +2 | head -1)"
    while IFS= read -r dep; do
        [[ -z "$dep" ]] && continue
        if [[ "$(resolver "$dep" "$f" "$exe")" == "externa" ]]; then
            echo "  dependência fora do sistema: ${f#"$NOVO"/} -> $dep" >&2
            problemas=$((problemas + 1))
        fi
    done < <(otool -L "$f" | tail -n +2 | awk '{print $1}' | grep -vxF -e "${id:-/nenhum}" || true)
done < <(find "$NOVO" -type f -print0)
[[ $problemas -eq 0 ]] || falhar "$problemas dependências fora do sistema"
info "otool -L: $total arquivos Mach-O, só dependências do sistema ou internas"
otool -L "$NOVO/ffmpeg" "$NOVO/ffprobe" "$NOVO/deno" "$NOVO/yt-dlp/yt-dlp_macos" | sed 's/^/    /'

# --- 5. Teste rápido, sem Homebrew no PATH -----------------------------------
LIMPO=(env -i PATH=/usr/bin:/bin HOME="$TRABALHO" TMPDIR="$TRABALHO" LANG=en_US.UTF-8)
"${LIMPO[@]}" "$NOVO/ffmpeg" -hide_banner -version | head -1
"${LIMPO[@]}" "$NOVO/ffprobe" -hide_banner -version | head -1
"${LIMPO[@]}" "$NOVO/deno" --version | head -1
echo "yt-dlp $("${LIMPO[@]}" "$NOVO/yt-dlp/yt-dlp_macos" --ignore-config --version)"
codificadores="$("${LIMPO[@]}" "$NOVO/ffmpeg" -hide_banner -encoders 2>/dev/null)"
decodificadores="$("${LIMPO[@]}" "$NOVO/ffmpeg" -hide_banner -decoders 2>/dev/null)"
for c in hevc_videotoolbox h264_videotoolbox aac_at libmp3lame; do
    grep -qw "$c" <<< "$codificadores" || falhar "ffmpeg sem o codificador $c"
done
for c in libdav1d vp9 h264 opus aac; do
    grep -qw "$c" <<< "$decodificadores" || falhar "ffmpeg sem o decodificador $c"
done

# --- 6. Troca atômica --------------------------------------------------------
{
    echo "# Gerado por preparar.sh em $(date -u +%Y-%m-%dT%H:%M:%SZ). Não edite."
    cat "$TRABALHO/versoes.tsv"
} > "$NOVO/VERSOES.tsv"
if [[ -d "$DESTINO" ]]; then
    mv "$DESTINO" "$TRABALHO/bin-antigo"
fi
mv "$NOVO" "$DESTINO"
info "Ferramentas prontas em $DESTINO ($(du -sh "$DESTINO" | awk '{print $1}'))"
