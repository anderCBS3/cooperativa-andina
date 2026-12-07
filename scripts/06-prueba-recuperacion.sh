#!/usr/bin/env bash
# Requisito 12: prueba real de recuperación.
#   1. Toma el resumen (transferencias y suma de saldos) antes.
#   2. Restaura PostgreSQL a un servidor NUEVO (point-in-time restore).
#   3. Reconecta la API al servidor restaurado y mide RTO.
#   4. Compara la suma de saldos y las transferencias (RPO/consistencia).
#   5. Deja la plataforma como estaba y verifica que Terraform no tenga cambios.
# Uso: ./scripts/06-prueba-recuperacion.sh <IP>
set -euo pipefail
source "$(dirname "$0")/lib.sh"

IP="${1:?Uso: $0 <IP>}"
RG="$(rg_name)"
PG="$(tf_output postgres_fqdn | cut -d. -f1)"
LOG="$EVIDENCIAS/06-recuperacion.log"
RESTORE="${PG}-restore"
mkdir -p "$EVIDENCIAS"
exec > >(tee -a "$LOG") 2>&1

echo "===== PRUEBA DE RECUPERACIÓN $(date -u +%FT%TZ) ====="
echo ">> Resumen ANTES:"
ANTES="$(curl -s "http://$IP/transferencias/resumen")"
echo "$ANTES"
SUMA_ANTES="$(echo "$ANTES" | python3 -c 'import sys,json;print(json.load(sys.stdin)["suma_saldos_bs"])')"
TX_ANTES="$(echo "$ANTES" | python3 -c 'import sys,json;print(json.load(sys.stdin)["transferencias"])')"
ULTIMA="$(echo "$ANTES" | python3 -c 'import sys,json;print(json.load(sys.stdin)["ultima_transferencia"])')"

INICIO="$(date -u +%FT%TZ)"
T0=$(date +%s)
echo ">> Hora de inicio del incidente simulado: $INICIO"

echo ">> Restaurando $PG a $RESTORE (point-in-time restore)…"
# La política de etiquetas DENIEGA cualquier recurso sin centro_costo/entorno/
# propietario, y `az postgres flexible-server restore` no acepta --tags.
# Por eso se hace por REST incluyendo las etiquetas en el cuerpo.
SUB="$(az account show --query id -o tsv)"
LOC="$(tf_output location)"
HORA="$(date -u -d '-5 minutes' +%Y-%m-%dT%H:%M:%SZ)"
BODY="$(python3 - "$PG" "$SUB" "$RG" "$HORA" <<'PY'
import json, sys
servidor, sub, rg, hora = sys.argv[1:5]
print(json.dumps({
    "location": "chilecentral",
    "tags": {
        "centro_costo": "AAS8501",
        "entorno": "prod",
        "propietario": "Equipo Cooperativa Andina",
    },
    "sku": {"name": "Standard_B1ms", "tier": "Burstable"},
    "properties": {
        "createMode": "PointInTimeRestore",
        "sourceServerResourceId": f"/subscriptions/{sub}/resourceGroups/{rg}/providers/Microsoft.DBforPostgreSQL/flexibleServers/{servidor}",
        "pointInTimeUTC": hora,
    },
}))
PY
)"
az rest --method put \
  --headers "Content-Type=application/json" \
  --url "https://management.azure.com/subscriptions/$SUB/resourceGroups/$RG/providers/Microsoft.DBforPostgreSQL/flexibleServers/$RESTORE?api-version=2024-08-01" \
  --body "$BODY" >/dev/null
echo "   restauración solicitada a las $HORA (región $LOC)"

echo ">> Esperando a que el servidor restaurado esté listo…"
for i in $(seq 1 120); do
  ESTADO="$(az postgres flexible-server show -g "$RG" -n "$RESTORE" --query state -o tsv 2>/dev/null || echo creando)"
  echo "   estado: $ESTADO"
  [ "$ESTADO" = "Ready" ] && break
  sleep 10
done
T1=$(date +%s)
echo ">> Servidor restaurado listo. RTO de base de datos: $((T1-T0)) s"

NUEVO_FQDN="$(az postgres flexible-server show -g "$RG" -n "$RESTORE" --query fullyQualifiedDomainName -o tsv)"
echo ">> Nuevo FQDN: $NUEVO_FQDN"

echo ">> Reconectando la API al servidor restaurado…"
kubectl -n banca patch configmap banca-config --type merge -p "{\"data\":{\"DB_HOST\":\"$NUEVO_FQDN\"}}"
kubectl -n banca rollout restart deployment/banca-api
kubectl -n banca rollout status deployment/banca-api --timeout=300s
T2=$(date +%s)
echo ">> API reconectada. RTO total: $((T2-T0)) s"

echo ">> Resumen DESPUÉS:"
DESPUES="$(curl -s "http://$IP/transferencias/resumen")"
echo "$DESPUES"
SUMA_DESPUES="$(echo "$DESPUES" | python3 -c 'import sys,json;print(json.load(sys.stdin)["suma_saldos_bs"])')"
TX_DESPUES="$(echo "$DESPUES" | python3 -c 'import sys,json;print(json.load(sys.stdin)["transferencias"])')"

python3 - "$SUMA_ANTES" "$SUMA_DESPUES" "$TX_ANTES" "$TX_DESPUES" "$ULTIMA" <<'PY'
import sys
sa, sd, ta, td, ultima = sys.argv[1:6]
sa, sd, ta, td = float(sa), float(sd), int(ta), int(td)
print(f"Suma de saldos antes:   {sa:.2f}")
print(f"Suma de saldos después: {sd:.2f}")
print(f"Diferencia:             {sd-sa:.2f}  (debe ser 0.00)")
print(f"Transferencias antes:   {ta}")
print(f"Transferencias después: {td}")
print(f"Transferencias perdidas:{ta-td}")
print(f"Última transferencia antes del corte: {ultima}")
PY

echo ">> Revertiendo la plataforma al servidor original…"
FQDN_ORIGINAL="$(tf_output postgres_fqdn)"
kubectl -n banca patch configmap banca-config --type merge -p "{\"data\":{\"DB_HOST\":\"$FQDN_ORIGINAL\"}}"
kubectl -n banca rollout restart deployment/banca-api
kubectl -n banca rollout status deployment/banca-api --timeout=300s
echo ">> Borrando el servidor restaurado (fuera del estado de Terraform)…"
az postgres flexible-server delete -g "$RG" -n "$RESTORE" --yes
echo ">> Verificando que Terraform sigue consistente con lo desplegado:"
tf plan -var-file=prod.tfvars -detailed-exitcode -input=false | tail -5 || echo "Hay cambios pendientes (revisar)"
echo "===== FIN $(date -u +%FT%TZ) ====="
