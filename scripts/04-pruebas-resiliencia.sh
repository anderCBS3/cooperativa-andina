#!/usr/bin/env bash
# Requisito 7: con tráfico corriendo, elimina un pod, vacía un nodo y publica
# una versión nueva. Mide la disponibilidad observada con scripts/trafico.sh.
# Uso: ./scripts/04-pruebas-resiliencia.sh <IP> [version-nueva]
set -euo pipefail
source "$(dirname "$0")/lib.sh"

IP="${1:?Uso: $0 <IP> [version-nueva]}"
VERSION_NUEVA="${2:-1.0.1}"
LOGIN="$(acr_login_server)"
mkdir -p "$EVIDENCIAS"
TRAZA="$EVIDENCIAS/04-resiliencia-trafico.log"

echo ">> Arrancando tráfico a 10 peticiones/s durante ~6 minutos…"
timeout -s INT 380 "$RAIZ/scripts/trafico.sh" "$IP" 10 > "$TRAZA" 2>&1 &
TRAFFIC_PID=$!
sleep 45

echo ">> (1/3) Eliminando un pod…"
POD="$(kubectl -n banca get pods -l app=banca-api -o jsonpath='{.items[0].metadata.name}')"
kubectl -n banca delete pod "$POD" --wait=false | tee "$EVIDENCIAS/04-eliminar-pod.log"
sleep 45

echo ">> (2/3) Vaciando un nodo (drain)…"
NODO="$(kubectl get nodes -o jsonpath='{.items[0].metadata.name}')"
kubectl drain "$NODO" --ignore-daemonsets --delete-emptydir-data --timeout=180s | tee "$EVIDENCIAS/04-drain-nodo.log"
sleep 60
kubectl uncordon "$NODO" | tee -a "$EVIDENCIAS/04-drain-nodo.log"

echo ">> (3/3) Publicando la versión $VERSION_NUEVA sin cortar el servicio…"
"$RAIZ/scripts/01-construir-imagen.sh" "$VERSION_NUEVA"
kubectl -n banca set image deployment/banca-api api="$LOGIN/banca:$VERSION_NUEVA" | tee "$EVIDENCIAS/04-rollout.log"
kubectl -n banca rollout status deployment/banca-api --timeout=300s | tee -a "$EVIDENCIAS/04-rollout.log"

echo ">> Deteniendo el tráfico y calculando disponibilidad…"
kill -INT "$TRAFFIC_PID" 2>/dev/null || true
wait "$TRAFFIC_PID" 2>/dev/null || true
tail -5 "$TRAZA" | tee "$EVIDENCIAS/04-disponibilidad.log"
