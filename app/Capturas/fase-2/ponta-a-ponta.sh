#!/bin/bash
# Teste ponta a ponta com o Downly.app (Debug) construído. Use pastas temporárias suas; apague-as no fim. Uso: ponta-a-ponta.sh <Downly.app> <pasta de trabalho> <pasta de capturas>
set -u
APP="$1"; T="$2"; CAP="$3"
LINK="https://www.youtube.com/watch?v=Z4C82eyhwgU"   # Caminandes 2 (Blender, CC BY)
rm -rf "$T"; mkdir -p "$T/sup" "$T/dest" "$CAP"
ferramentas_vivas() { ps -axo pid=,comm= | grep -F "$APP/Contents" | grep -v -F "MacOS/Downly" || true; }

echo "== 1: ponta a ponta (prévia, baixar, pausar, continuar, juntar, concluir, cancelar, sair no meio)"
open -g -n -W "$APP" --args -DownlyScript ponta-a-ponta -DownlyInput "$LINK" \
  -DownlySupportDirectory "$T/sup" -DownlyDestination "$T/dest" -DownlyCaptureDir "$CAP" \
  -DownlyReport "$T/relatorio-1.json" -DownlyQuitDuringDownload YES -DownlyAutoConfirmQuit YES
echo "saiu: $(date +%T)"
sleep 1
echo "-- ferramentas vivas depois de sair:"; ferramentas_vivas; echo "(fim)"
echo "-- fila.json:"; /usr/bin/python3 -I -c "import json,sys; d=json.load(open(sys.argv[1])); print([(e['item']['request']['id'], list(e['item']['state'].keys())) for e in d])" "$T/sup/fila.json"
echo "-- parciais:"; ls -R "$T/sup/Parciais" | head -20

echo "== 2: reabrir e continuar"
open -g -n -W "$APP" --args -DownlyScript reabrir \
  -DownlySupportDirectory "$T/sup" -DownlyDestination "$T/dest" -DownlyCaptureDir "$CAP" \
  -DownlyReport "$T/relatorio-2.json"
sleep 1
echo "-- ferramentas vivas no fim:"; ferramentas_vivas; echo "(fim)"
echo "-- destino:"; ls -la "$T/dest"
echo "-- parciais no fim:"; ls "$T/sup/Parciais" 2>/dev/null; echo "(fim)"
echo "-- fila.json no fim:"; ls "$T/sup/fila.json" 2>&1
echo "-- registro:"; cat "$T/sup/Baixados/registro.json"; ls "$T/sup/Baixados/Miniaturas"
