#!/usr/bin/env bash
# Requisito 8: sube la carga y demuestra que el HPA agrega réplicas; al parar,
# vuelven al mínimo. Uso: ./scripts/05-pruebas-hpa.sh <IP> [rps] [segundos]
set -euo pipefail
source "$(dirname "$0")/lib.sh"

IP="${1:?Uso: $0 <IP> [rps] [segundos]}"
RPS="${2:-40}"
DURACION="${3:-300}"
mkdir -p "$EVIDENCIAS"
LOG="$EVIDENCIAS/05-hpa.log"

echo ">> Estado inicial del HPA" | tee "$LOG"
kubectl -n banca get hpa banca-api | tee -a "$LOG"

echo ">> Generando $RPS peticiones/s durante $DURACION s…" | tee -a "$LOG"
timeout -s INT "$DURACION" "$RAIZ/scripts/trafico.sh" "$IP" "$RPS" > "$EVIDENCIAS/05-hpa-trafico.log" 2>&1 &
TRAFFIC_PID=$!

for i in $(seq 1 $((DURACION / 30))); do
  sleep 30
  echo "--- t=$((i*30))s ---" | tee -a "$LOG"
  kubectl -n banca get hpa banca-api | tee -a "$LOG"
  kubectl -n banca get pods -l app=banca-api --no-headers | wc -l | xargs echo "réplicas:" | tee -a "$LOG"
done

kill -INT "$TRAFFIC_PID" 2>/dev/null || true
wait "$TRAFFIC_PID" 2>/dev/null || true

echo ">> Esperando la bajada de réplicas (scale-down)…" | tee -a "$LOG"
for i in $(seq 1 10); do
  sleep 30
  kubectl -n banca get hpa banca-api | tee -a "$LOG"
done
