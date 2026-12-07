#!/usr/bin/env bash
# Crea el almacenamiento del estado remoto de Terraform (se ejecuta UNA sola vez).
# El estado y los secretos nunca se suben al repositorio Git.
set -euo pipefail

LOCATION="${LOCATION:-chilecentral}"
RG="${RG:-rg-coop-andina-tfstate}"
SA="${SA:-stcoopandina$(openssl rand -hex 3)}"
CONTAINER="${CONTAINER:-tfstate}"

az group create --name "$RG" --location "$LOCATION" \
  --tags centro_costo=AAS8501 entorno=compartido propietario="Equipo Cooperativa Andina" >/dev/null

az storage account create --name "$SA" --resource-group "$RG" --location "$LOCATION" \
  --sku Standard_LRS --kind StorageV2 --min-tls-version TLS1_2 \
  --allow-blob-public-access false --https-only true \
  --tags centro_costo=AAS8501 entorno=compartido propietario="Equipo Cooperativa Andina" >/dev/null

az storage container create --name "$CONTAINER" --account-name "$SA" --auth-mode login >/dev/null

cat <<EOF
Estado remoto creado.
  RG:        $RG
  Storage:   $SA
  Container: $CONTAINER

Copia estos valores en terraform/envs/prod/backend.hcl y terraform/envs/dev/backend.hcl:

resource_group_name  = "$RG"
storage_account_name = "$SA"
container_name       = "$CONTAINER"
EOF
