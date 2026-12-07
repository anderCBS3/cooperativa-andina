#!/usr/bin/env bash
# Construye la imagen en ACR, la escanea con Trivy y solo entonces permite
# desplegarla. Uso: ./scripts/01-construir-imagen.sh [version]
set -euo pipefail
source "$(dirname "$0")/lib.sh"

VERSION="${1:-1.0.0}"
ACR="$(acr_name)"
LOGIN="$(acr_login_server)"
mkdir -p "$EVIDENCIAS"

# ACR Tasks no está disponible en chilecentral (NoRegisteredProviderFound),
# así que se construye con Docker local y se hace push al ACR privado.
if ! command -v docker >/dev/null 2>&1; then
  echo "!! No hay Docker local."
  echo "   ACR Tasks no existe en chilecentral, así que no se puede usar 'az acr build'."
  echo "   Opciones:"
  echo "     1. Instalar Docker y volver a ejecutar este script."
  echo "     2. Construir en un ACR temporal de spaincentral y usar 'az acr import'."
  exit 1
fi

echo ">> Construyendo $LOGIN/banca:$VERSION con Docker local…"
az acr login --name "$ACR" >/dev/null
docker build \
  --tag "$LOGIN/banca:$VERSION" \
  --file "$RAIZ/app/Dockerfile" \
  "$RAIZ/app" | tee "$EVIDENCIAS/01-docker-build.log"
docker push "$LOGIN/banca:$VERSION" | tee -a "$EVIDENCIAS/01-docker-build.log"

echo ">> Escaneando la imagen con Trivy (HIGH/CRITICAL, sin vulnerabilidades sin arreglo)…"
TOKEN="$(az acr login -n "$ACR" --expose-token --query accessToken -o tsv)"
set +e
trivy image \
  --image-src remote \
  --username "00000000-0000-0000-0000-000000000000" \
  --password "$TOKEN" \
  --severity HIGH,CRITICAL \
  --ignore-unfixed \
  --no-progress \
  --exit-code 1 \
  "$LOGIN/banca:$VERSION" | tee "$EVIDENCIAS/01-trivy-scan.log"
SCAN=$?
set -e

if [ "$SCAN" -ne 0 ]; then
  echo "!! El escaneo encontró vulnerabilidades HIGH/CRITICAL. NO se despliega esta versión."
  echo "   (La imagen ya quedó en el ACR privado; bórrela con: az acr repository delete -n $ACR -t banca:$VERSION --yes)"
  exit 1
fi
echo ">> Imagen construida y aprobada por el escáner: $LOGIN/banca:$VERSION"
