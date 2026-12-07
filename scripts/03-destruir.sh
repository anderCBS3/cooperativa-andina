#!/usr/bin/env bash
# Destruye la plataforma completa (regla del proyecto: al terminar cada sesión).
set -euo pipefail
source "$(dirname "$0")/lib.sh"

echo ">> Destruyendo todos los recursos de la plataforma…"
tf destroy -var-file=prod.tfvars -auto-approve

cat <<'EOF'

Listo. Notas:
 - El Key Vault queda en soft-delete 7 días (purge protection); su nombre
   queda reservado hasta que expire. El sufijo aleatorio evita conflictos.
 - El estado remoto (Storage Account) NO se destruye: es el historial de Terraform.
 - Para volver a crear todo: terrafom -chdir=terraform/envs/prod apply -var-file=prod.tfvars
EOF
