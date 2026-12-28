#!/bin/bash
# Gera a versão de entrega do Downly, do zero: prepara as ferramentas embutidas, gera o projeto,
# compila em Release numa pasta temporária e deixa o app conferido em app/Entrega/Downly.app.
# Não instala nada em /Applications.
#
# Uso: app/gerar-app.sh [--sem-cache]
#   --sem-cache   baixa as ferramentas de novo em vez de usar Ferramentas/.cache/
#
# Precisa de: Xcode (xcodebuild) e XcodeGen (por padrão /opt/homebrew/bin/xcodegen; troque com
# XCODEGEN=/caminho). O app gerado não depende do Homebrew.
set -euo pipefail
export LC_ALL=C
export PATH=/usr/bin:/bin:/usr/sbin:/sbin

AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENTREGA="$AQUI/Entrega"
APP="$ENTREGA/Downly.app"
VERSAO_ESPERADA="1.1.0"
XCODEGEN="${XCODEGEN:-/opt/homebrew/bin/xcodegen}"

preparar_args=()
case "${1:-}" in
    "") ;;
    --sem-cache) preparar_args=(--sem-cache) ;;
    *) echo "Uso: $0 [--sem-cache]" >&2; exit 64 ;;
esac

falhar() { echo "ERRO: $*" >&2; exit 1; }
etapa() { echo; echo "== $*"; }
ok() { echo "   ok: $*"; }

[[ -x "$XCODEGEN" ]] || falhar "XcodeGen não encontrado em $XCODEGEN (defina XCODEGEN=/caminho/xcodegen)"
command -v xcodebuild >/dev/null || falhar "xcodebuild não encontrado (instale o Xcode)"

TRABALHO="$(mktemp -d /tmp/downly-entrega.XXXXXX)"
trap 'rm -rf "$TRABALHO"' EXIT

etapa "1. Ferramentas (yt-dlp, ffmpeg, ffprobe, deno), baixadas e conferidas por SHA-256"
"$AQUI/Ferramentas/preparar.sh" "${preparar_args[@]+"${preparar_args[@]}"}"

etapa "2. Projeto Xcode a partir do project.yml"
(cd "$AQUI" && "$XCODEGEN" generate --spec project.yml --quiet)
ok "Downly.xcodeproj gerado"

etapa "3. Compilação em Release (pasta temporária, do zero)"
LOG="$TRABALHO/xcodebuild.log"
if ! (cd "$AQUI" && xcodebuild -project Downly.xcodeproj -scheme Downly -configuration Release \
        -destination 'platform=macOS,arch=arm64' -derivedDataPath "$TRABALHO/dd" \
        DEPLOYMENT_POSTPROCESSING=YES STRIP_INSTALLED_PRODUCT=YES STRIP_STYLE=debugging \
        build >"$LOG" 2>&1); then
    grep -E "error:" "$LOG" | sort -u | head -20 >&2 || true
    falhar "a compilação falhou (log completo: rode de novo com o xcodebuild à mão)"
fi
# Avisos do compilador (Swift e Clang) contam como falha: a entrega sai sem nenhum.
avisos="$(grep -E '^/.*\.(swift|m|h|c):[0-9]+:[0-9]+: warning:' "$LOG" | sort -u || true)"
if [[ -n "$avisos" ]]; then
    echo "$avisos" >&2
    falhar "a compilação teve avisos do compilador"
fi
ok "BUILD SUCCEEDED, sem avisos do compilador"

etapa "4. Cópia para app/Entrega/"
mkdir -p "$ENTREGA"
printf '# Gerado por app/gerar-app.sh; fica fora do controle de versão.\n*\n!.gitignore\n' >"$ENTREGA/.gitignore"
rm -rf "$APP"
ditto "$TRABALHO/dd/Build/Products/Release/Downly.app" "$APP"
ok "$APP"

etapa "5. Conferência"
codesign --verify --deep --strict "$APP" || falhar "assinatura inválida"
ok "codesign --verify --deep --strict"

flags="$(codesign -dv "$APP" 2>&1 | sed -n 's/^CodeDirectory.*flags=\([^ ]*\).*/\1/p')"
[[ "$flags" == *runtime* ]] || falhar "o app não tem hardened runtime (flags=$flags)"
ok "hardened runtime ($flags)"

entitlements="$(codesign -d --entitlements - --xml "$APP" 2>/dev/null || true)"
if grep -q "get-task-allow" <<<"$entitlements"; then
    falhar "o Release saiu com com.apple.security.get-task-allow"
fi
ok "sem com.apple.security.get-task-allow"

versao="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
[[ "$versao" == "$VERSAO_ESPERADA" ]] || falhar "versão $versao (esperada $VERSAO_ESPERADA)"
identificador="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist")"
ok "versão $versao, identificador $identificador"

# Cada ferramenta roda de dentro do bundle sem o PATH do terminal (como aberto pelo Finder).
limpo=(env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$TRABALHO/home")
mkdir -p "$TRABALHO/home"
ytdlp="$("${limpo[@]}" "$APP/Contents/Resources/yt-dlp/yt-dlp_macos" --version)" || falhar "yt-dlp não abre"
ffmpeg="$("${limpo[@]}" "$APP/Contents/Helpers/ffmpeg" -hide_banner -version | head -1)" || falhar "ffmpeg não abre"
ffprobe="$("${limpo[@]}" "$APP/Contents/Helpers/ffprobe" -hide_banner -version | head -1)" || falhar "ffprobe não abre"
deno="$("${limpo[@]}" "$APP/Contents/Helpers/deno" --version | head -1)" || falhar "deno não abre"
ok "yt-dlp $ytdlp | $ffmpeg | $ffprobe | $deno"

# Agentes de IA: o downly-mcp abre sozinho e responde ao protocolo (sem app atendendo no socket).
mcp="$(printf '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}\n' \
    | "${limpo[@]}" DOWNLY_SOCKET="$TRABALHO/ninguem.sock" "$APP/Contents/Helpers/downly-mcp")" \
    || falhar "downly-mcp não abre"
grep -q '"name":"downly"' <<<"$mcp" || falhar "downly-mcp não respondeu ao initialize"
mcp_flags="$(codesign -dv "$APP/Contents/Helpers/downly-mcp" 2>&1 | sed -n 's/^CodeDirectory.*flags=\([^ ]*\).*/\1/p')"
[[ "$mcp_flags" == *runtime* ]] || falhar "o downly-mcp não tem hardened runtime (flags=$mcp_flags)"
[[ -z "$(codesign -d --entitlements - --xml "$APP/Contents/Helpers/downly-mcp" 2>/dev/null)" ]] \
    || falhar "o downly-mcp saiu com entitlements (veja DownlyMCP/assinar.sh)"
ok "downly-mcp (agentes de IA) responde, com hardened runtime e sem entitlements"

while IFS= read -r -d '' f; do
    [[ "$(file -b "$f")" == Mach-O* ]] || continue
    if otool -L "$f" | grep -q "/opt/homebrew\|/usr/local/"; then
        falhar "$f depende de biblioteca de fora do sistema"
    fi
done < <(find "$APP/Contents" -type f -print0)
ok "nenhum Mach-O depende de /opt/homebrew ou /usr/local"

if strings "$APP/Contents/MacOS/Downly" | grep -q "DownlyScript\|DownlySupportDirectory"; then
    falhar "o modo de depuração entrou no Release"
fi
ok "sem o modo de depuração (opções -Downly*)"

# Os símbolos de depuração guardam as pastas deste Mac, com o nome do usuário.
if grep -rqaF "$HOME" "$APP" || grep -rqaF "$AQUI" "$APP"; then
    falhar "o app contém caminhos deste Mac (nome do usuário)"
fi
ok "sem caminhos deste Mac"

tamanho="$(du -sh "$APP" | awk '{print $1}')"
echo
echo "Pronto: $APP ($tamanho), versão $versao. Nada foi instalado em /Applications."
