#!/bin/bash
# Copia as ferramentas de app/Ferramentas/bin/ para dentro do Downly.app e assina cada
# executável e biblioteca com a identidade do app e hardened runtime.
#
# Na fase de build do Xcode (veja README.md) roda sem argumentos e lê as variáveis do Xcode:
#   CODESIGNING_FOLDER_PATH (ou TARGET_BUILD_DIR/WRAPPER_NAME), EXPANDED_CODE_SIGN_IDENTITY,
#   CODE_SIGNING_ALLOWED e CONFIGURATION.
# Fora do Xcode:
#   ./assinar.sh --app /caminho/Downly.app [--identidade "-" | "Developer ID Application: ..."]
#
# Onde cada coisa fica no bundle:
#   Contents/Helpers/ffmpeg, ffprobe, deno    executáveis de arquivo único
#   Contents/Resources/yt-dlp/                yt-dlp_macos + _internal/ (a pasta mistura código e
#                                             dados; em Helpers o codesign recusa os dados)
#   Contents/Resources/ferramentas-versoes.tsv
set -euo pipefail
export LC_ALL=C
export PATH=/usr/bin:/bin:/usr/sbin:/sbin

AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ORIGEM="$AQUI/bin"
ENTITLEMENTS="$AQUI/entitlements"

app="${CODESIGNING_FOLDER_PATH:-}"
if [[ -z "$app" && -n "${TARGET_BUILD_DIR:-}" && -n "${WRAPPER_NAME:-}" ]]; then
    app="$TARGET_BUILD_DIR/$WRAPPER_NAME"
fi
identidade="${EXPANDED_CODE_SIGN_IDENTITY:-}"
[[ "${CODE_SIGNING_ALLOWED:-YES}" == "NO" || -z "$identidade" ]] && identidade="-"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --app) app="$2"; shift 2 ;;
        --identidade) identidade="$2"; shift 2 ;;
        --origem) ORIGEM="$2"; shift 2 ;;
        *) echo "Argumento desconhecido: $1" >&2; exit 64 ;;
    esac
done

falhar() { echo "error: $*" >&2; exit 1; }
[[ -n "$app" && -d "$app/Contents" ]] || falhar "bundle não encontrado (use --app ou rode pela fase de build do Xcode)"
for f in ffmpeg ffprobe deno yt-dlp/yt-dlp_macos VERSOES.tsv; do
    [[ -e "$ORIGEM/$f" ]] || falhar "falta $ORIGEM/$f. Rode app/Ferramentas/preparar.sh antes do build."
done

# Carimbo de tempo só para assinatura de distribuição (Release com identidade real).
carimbo=(--timestamp=none)
if [[ "$identidade" != "-" && "${CONFIGURATION:-Release}" == "Release" ]]; then
    carimbo=(--timestamp)
fi

assinar() { # caminho [entitlements]
    local args=(--force --sign "$identidade" --options runtime "${carimbo[@]}")
    [[ -n "${2:-}" ]] && args+=(--entitlements "$2")
    codesign "${args[@]}" "$1" 2>&1 | grep -v ': replacing existing signature$' || true
    codesign --verify --strict "$1" || falhar "assinatura inválida em $1"
}

helpers="$app/Contents/Helpers"
recursos="$app/Contents/Resources"
mkdir -p "$helpers" "$recursos"

# Cópia limpa: nada de restos de um build anterior.
rm -rf "$recursos/yt-dlp" "$helpers/ffmpeg" "$helpers/ffprobe" "$helpers/deno"
ditto "$ORIGEM/ffmpeg" "$helpers/ffmpeg"
ditto "$ORIGEM/ffprobe" "$helpers/ffprobe"
ditto "$ORIGEM/deno" "$helpers/deno"
ditto "$ORIGEM/yt-dlp" "$recursos/yt-dlp"
ditto "$ORIGEM/VERSOES.tsv" "$recursos/ferramentas-versoes.tsv"
xattr -cr "$helpers" "$recursos/yt-dlp"

# De dentro para fora: bibliotecas, framework, executáveis.
while IFS= read -r -d '' f; do
    [[ "$f" == *.framework/* ]] && continue
    assinar "$f"
done < <(find "$recursos/yt-dlp/_internal" -type f \( -name '*.so' -o -name '*.dylib' \) -print0)
while IFS= read -r -d '' versao; do
    assinar "$versao"
done < <(find "$recursos/yt-dlp/_internal" -path '*.framework/Versions/*' -type d -prune ! -name Current -print0)
assinar "$recursos/yt-dlp/yt-dlp_macos" "$ENTITLEMENTS/yt-dlp.entitlements"
assinar "$helpers/deno" "$ENTITLEMENTS/deno.entitlements"
assinar "$helpers/ffmpeg"
assinar "$helpers/ffprobe"

# Nenhum Mach-O pode ficar sem assinatura.
while IFS= read -r -d '' f; do
    [[ "$(file -b "$f")" == Mach-O* ]] || continue
    codesign --verify --strict "$f" 2>/dev/null || falhar "ficou sem assinatura: $f"
done < <(find "$helpers" "$recursos/yt-dlp" -type f -print0)

echo "Ferramentas embutidas e assinadas em $app (identidade: $identidade)"
