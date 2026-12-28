#!/bin/bash
# Testa assinar.sh num bundle de mentira assinado ad hoc, com hardened runtime:
# monta Falso.app, roda assinar.sh, assina o app por fora (como o Xcode faz), confere
# tudo com codesign --strict e executa cada ferramenta de dentro do bundle com um
# ambiente mínimo, sem /opt/homebrew no PATH.
set -euo pipefail
export LC_ALL=C
export PATH=/usr/bin:/bin:/usr/sbin:/sbin

AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TEMP="$(mktemp -d "${TMPDIR:-/tmp}/downly-teste-assinatura.XXXXXX")"
trap 'rm -rf "$TEMP"' EXIT

app="$TEMP/Falso.app"
mkdir -p "$app/Contents/MacOS"
printf 'int main(void) { return 0; }\n' > "$TEMP/main.c"
clang -arch arm64 -mmacosx-version-min=15.0 -o "$app/Contents/MacOS/Falso" "$TEMP/main.c"
/usr/libexec/PlistBuddy \
    -c "Add :CFBundleIdentifier string br.exemplo.falso" \
    -c "Add :CFBundleExecutable string Falso" \
    -c "Add :CFBundlePackageType string APPL" \
    "$app/Contents/Info.plist" >/dev/null

"$AQUI/assinar.sh" --app "$app" --identidade -
codesign --force --sign - --options runtime --timestamp=none "$app"
codesign --verify --deep --strict --verbose=1 "$app"

echo "== Entitlements"
codesign -d --entitlements - --xml "$app/Contents/Helpers/deno" 2>/dev/null | grep -o 'com.apple.security[a-z.-]*'
codesign -d --entitlements - --xml "$app/Contents/Resources/yt-dlp/yt-dlp_macos" 2>/dev/null | grep -o 'com.apple.security[a-z.-]*'
for f in "$app/Contents/Helpers/"* "$app/Contents/Resources/yt-dlp/yt-dlp_macos"; do
    detalhes="$(codesign -dv "$f" 2>&1)"
    grep -q 'flags=.*runtime' <<< "$detalhes" || { echo "sem hardened runtime: $f" >&2; exit 1; }
done

echo "== Execução de dentro do bundle"
limpo=(env -i PATH=/usr/bin:/bin HOME="$TEMP" TMPDIR="$TEMP" LANG=en_US.UTF-8 SSL_CERT_FILE=/etc/ssl/cert.pem)
"${limpo[@]}" "$app/Contents/Helpers/deno" eval 'let s = 0; for (let i = 0; i < 1e7; i++) s += i; console.log("deno com JIT:", s)'
echo "yt-dlp: $("${limpo[@]}" "$app/Contents/Resources/yt-dlp/yt-dlp_macos" --ignore-config --version)"
alvos="$("${limpo[@]}" "$app/Contents/Resources/yt-dlp/yt-dlp_macos" --ignore-config --list-impersonate-targets 2>/dev/null)"
grep -q curl_cffi <<< "$alvos" && echo "yt-dlp: curl_cffi carregado"
"${limpo[@]}" "$app/Contents/Helpers/ffmpeg" -v error -f lavfi -i testsrc=size=640x360:rate=24 -t 1 \
    -c:v hevc_videotoolbox -tag:v hvc1 "$TEMP/teste.mp4"
"${limpo[@]}" "$app/Contents/Helpers/ffprobe" -v error -show_entries stream=codec_name -of csv=p=0 "$TEMP/teste.mp4" \
    | sed 's/^/ffmpeg + ffprobe (VideoToolbox): /'
echo "OK: bundle de teste assinado e ferramentas funcionando."
