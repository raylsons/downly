#!/bin/bash
# Teste ponta a ponta REAL da fase 3 com o Downly.app (Debug) construído: música em M4A, MP3 e WAV,
# playlist parcial até o fim com um item que falha e volta, sair no meio, reabrir e continuar, e a
# oferta de playlist num link de vídeo. Conteúdo de licença livre; tudo numa pasta temporária sua.
#
# Faz poucos pedidos ao YouTube (1 música, 3 + 3 itens curtos de playlist, 1 prévia) e PARA no primeiro
# sinal de bloqueio ("Sign in to confirm you're not a bot", HTTP 429): insistir prolonga o bloqueio.
#
# Uso: ponta-a-ponta.sh <Downly.app> <pasta de trabalho> <pasta de capturas>
set -u
APP="$1"; T="$2"; CAP="$3"
MUSICA="https://music.youtube.com/watch?v=MdzF0rFOC9Y"                          # Kevin MacLeod, CC BY 4.0
PLAYLIST="https://www.youtube.com/playlist?list=PLav47HAVZMjnTFVZL-aImCQIC0uLZtNCz"  # Blender Open Movies
VIDEO_NA_PLAYLIST="https://www.youtube.com/watch?v=39h7ZJbRcsw&list=PLav47HAVZMjnTFVZL-aImCQIC0uLZtNCz"
rm -rf "$T"; mkdir -p "$T/sup" "$T/videos" "$T/musicas" "$CAP"

ferramentas_vivas() { ps -axo pid=,comm= | grep -F "$APP/Contents" | grep -v -F "MacOS/Downly" || true; }

# Lê o relatório do roteiro; sai com 2 se o YouTube recusou a conexão.
conferir() {
  local rel="$1" etapa="$2"
  if grep -q -E 'blockedByYouTube|pediu uma pausa|recusando pedidos|not a bot|HTTP Error 429' "$rel" 2>/dev/null; then
    echo "!! $etapa: o YouTube está recusando pedidos desta conexão. Parei aqui; tente de novo mais tarde."
    exit 2
  fi
  /usr/bin/python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1])); print("   ok:", d["ok"], "falhas:", d["falhas"])' "$rel"
}

rodar() {  # rodar <nome> <argumentos do roteiro...>
  local nome="$1"; shift
  echo "== $nome"
  open -g -n -W "$APP" --args "$@" -DownlySupportDirectory "$T/sup" -DownlyDestination "$T/videos" \
    -DownlyMusicDestination "$T/musicas" -DownlyCaptureDir "$CAP" -DownlyReport "$T/$nome.json"
  sleep 1
  conferir "$T/$nome.json" "$nome"
  echo "   ferramentas vivas: $(ferramentas_vivas | wc -l | tr -d ' ')"
}

rodar musica -DownlyScript musica -DownlyInput "$MUSICA"
rodar playlist -DownlyScript playlist -DownlyInput "$PLAYLIST" -DownlyPlaylistCount 3 -DownlyFailNth 2 \
  -DownlyQuitDuringDownload YES -DownlyAutoConfirmQuit YES
rodar reabrir -DownlyScript reabrir
rodar oferta -DownlyScript capturar -DownlyCaptureName oferta-de-playlist -DownlyInput "$VIDEO_NA_PLAYLIST"

echo "== resultado"
echo "-- músicas:"; ls -la "$T/musicas"
echo "-- parciais no fim:"; ls "$T/sup/Parciais" 2>/dev/null; echo "(fim)"
echo "-- fila.json no fim:"; ls "$T/sup/fila.json" 2>&1
echo "-- ferramentas vivas no fim:"; ferramentas_vivas; echo "(fim)"
echo "Apague $T quando terminar de conferir."
