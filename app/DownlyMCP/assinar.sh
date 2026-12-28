#!/bin/bash
# Assina o downly-mcp dentro do Downly.app com a identidade do app e hardened runtime, sem
# entitlements (como ffmpeg e deno em Ferramentas/assinar.sh).
#
# O alvo downly-mcp é compilado sem assinatura do Xcode: o Xcode põe
# com.apple.application-identifier em toda ferramenta assinada por ele, e com um Developer ID
# essa entitlement sem perfil de provisionamento impediria o programa de abrir.
#
# Roda como fase de build do app (veja project.yml) e lê as variáveis do Xcode:
#   CODESIGNING_FOLDER_PATH (ou TARGET_BUILD_DIR/WRAPPER_NAME), EXPANDED_CODE_SIGN_IDENTITY,
#   CODE_SIGNING_ALLOWED e CONFIGURATION.
set -euo pipefail
export LC_ALL=C
export PATH=/usr/bin:/bin:/usr/sbin:/sbin

app="${CODESIGNING_FOLDER_PATH:-}"
if [[ -z "$app" && -n "${TARGET_BUILD_DIR:-}" && -n "${WRAPPER_NAME:-}" ]]; then
    app="$TARGET_BUILD_DIR/$WRAPPER_NAME"
fi
identidade="${EXPANDED_CODE_SIGN_IDENTITY:-}"
[[ "${CODE_SIGNING_ALLOWED:-YES}" == "NO" || -z "$identidade" ]] && identidade="-"

falhar() { echo "error: $*" >&2; exit 1; }
helper="$app/Contents/Helpers/downly-mcp"
[[ -f "$helper" ]] || falhar "falta $helper (o alvo downly-mcp é copiado para Contents/Helpers pelo project.yml)"

carimbo=(--timestamp=none)
if [[ "$identidade" != "-" && "${CONFIGURATION:-Release}" == "Release" ]]; then
    carimbo=(--timestamp)
fi

codesign --force --sign "$identidade" --options runtime --identifier com.downly.app.mcp "${carimbo[@]}" "$helper" 2>&1 \
    | grep -v ': replacing existing signature$' || true
codesign --verify --strict "$helper" || falhar "assinatura inválida em $helper"
echo "downly-mcp assinado em $helper (identidade: $identidade)"
