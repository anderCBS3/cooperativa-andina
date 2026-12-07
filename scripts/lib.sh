#!/usr/bin/env bash
# Funciones comunes para los scripts del proyecto.
set -euo pipefail

RAIZ="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TF_DIR="$RAIZ/terraform/envs/prod"
K8S_DIR="$RAIZ/k8s"
RENDER_DIR="$K8S_DIR/rendered"
EVIDENCIAS="$RAIZ/docs/evidencias"
export TF_IN_AUTOMATION=1

# El estado remoto se autentica con la llave del Storage Account, que se lee
# en caliente y nunca se escribe en el repositorio.
estado_arm_access_key() {
  local rg sa
  rg="$(grep -E '^\s*resource_group_name' "$TF_DIR/backend.hcl" | cut -d'"' -f2)"
  sa="$(grep -E '^\s*storage_account_name' "$TF_DIR/backend.hcl" | cut -d'"' -f2)"
  az storage account keys list -g "$rg" -n "$sa" --query "[0].value" -o tsv
}
export ARM_ACCESS_KEY="${ARM_ACCESS_KEY:-$(estado_arm_access_key)}"

tf() {
  terraform -chdir="$TF_DIR" "$@"
}

tf_output() {
  tf output -raw "$1"
}

tf_outputs_json() {
  tf output -json
}

acr_name() { tf_output acr_name; }
acr_login_server() { tf_output acr_login_server; }
aks_name() { tf_output aks_name; }
rg_name() { tf_output resource_group_name; }
