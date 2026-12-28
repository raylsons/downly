#!/bin/bash
# Monta os arquivos para compartilhar, a partir de Entrega/Downly.app (rode gerar-app.sh antes):
#   Entrega/compartilhar/Downly-<versão>.dmg
#   Entrega/compartilhar/Downly-<versão>-codigo-fonte-gpl.tar
#   Entrega/compartilhar/SHA256SUMS.txt
# Não publica nada. Sem Developer ID, o macOS bloqueia a primeira abertura em outros Macs.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin

AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP="$AQUI/Entrega/Downly.app"
SAIDA="$AQUI/Entrega/compartilhar"
falhar() { echo "ERRO: $*" >&2; exit 1; }

[[ -d "$APP" ]] || falhar "falta $APP: rode ./gerar-app.sh"
codesign --verify --deep --strict "$APP" || falhar "assinatura inválida"
! grep -rqaF "$HOME" "$APP" || falhar "o app contém caminhos deste Mac"
V="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
DMG="$SAIDA/Downly-$V.dmg"

T="$(mktemp -d /tmp/downly-dmg.XXXXXX)"
trap 'hdiutil detach "$T/m" -quiet 2>/dev/null || true; rm -rf "$T"' EXIT
mkdir -p "$SAIDA" "$T/raiz" "$T/m"
ditto --noextattr --noqtn "$APP" "$T/raiz/Downly.app"
ln -s /Applications "$T/raiz/Applications"
textutil -convert rtf -encoding UTF-8 -output "$T/raiz/Como abrir.rtf" "$AQUI/Distribuicao/como-abrir.html"
rm -f "$DMG"
hdiutil create -quiet -volname Downly -srcfolder "$T/raiz" -fs HFS+ -format ULFO "$DMG"

# Confere o que a outra pessoa vai receber.
hdiutil verify -quiet "$DMG"
hdiutil attach "$DMG" -quiet -nobrowse -readonly -mountpoint "$T/m"
codesign --verify --deep --strict "$T/m/Downly.app" || falhar "assinatura inválida dentro do DMG"
diff -r --no-dereference "$APP" "$T/m/Downly.app" >/dev/null || falhar "o app do DMG é diferente do original"
hdiutil detach "$T/m" -quiet

"$AQUI/Distribuicao/baixar-fontes.sh" "$SAIDA/Downly-$V-codigo-fonte-gpl.tar"
(cd "$SAIDA" && shasum -a 256 "Downly-$V.dmg" "Downly-$V-codigo-fonte-gpl.tar" >SHA256SUMS.txt)
echo; ls -lh "$SAIDA"
