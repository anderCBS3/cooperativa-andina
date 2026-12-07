#!/usr/bin/env bash
# Descarga credenciales del clúster, renderiza los manifiestos con los valores
# de Terraform y despliega la API. Uso: ./scripts/02-desplegar-app.sh [version]
set -euo pipefail
source "$(dirname "$0")/lib.sh"

VERSION="${1:-1.0.0}"

if [ "$(tf_output aks_habilitado)" != "true" ]; then
  cat <<'EOF'
!! AKS está deshabilitado (habilitar_aks = false).

   Motivo: el tenant de Entra ID no permite crear identidades administradas
   (cuota de objetos agotada). Cuando el administrador la amplíe:

     1. Editar terraform/envs/prod/prod.tfvars y poner  habilitar_aks = true
     2. terraform -chdir=terraform/envs/prod apply -var-file=prod.tfvars
     3. Volver a ejecutar este script.

EOF
  exit 1
fi

RG="$(rg_name)"
AKS="$(aks_name)"
LOGIN="$(acr_login_server)"

echo ">> Obteniendo credenciales de $AKS…"
az aks get-credentials --resource-group "$RG" --name "$AKS" --overwrite-existing >/dev/null

echo ">> Renderizando manifiestos en k8s/rendered/…"
rm -rf "$RENDER_DIR"
mkdir -p "$RENDER_DIR"
python3 - "$TF_DIR" "$K8S_DIR" "$RENDER_DIR" "$LOGIN" "$VERSION" <<'PY'
import json, os, subprocess, sys

tf_dir, k8s_dir, out_dir, login, version = sys.argv[1:6]
raw = subprocess.check_output(["terraform", f"-chdir={tf_dir}", "output", "-json"], text=True)
o = json.loads(raw)

reemplazos = {
    "__DB_HOST__": o["postgres_fqdn"]["value"],
    "__DB_NAME__": o["postgres_db"]["value"],
    "__DB_USER__": o["postgres_user"]["value"],
    "__UAMI_CLIENT_ID__": o["uami_client_id"]["value"],
    "__KV_NAME__": o["key_vault_name"]["value"],
    "__TENANT_ID__": o["tenant_id"]["value"],
    "__IMAGE__": f'{login}/banca:{version}',
    "__APP_VERSION__": version,
}

for nombre in sorted(os.listdir(k8s_dir)):
    if not nombre.endswith(".yaml"):
        continue
    with open(os.path.join(k8s_dir, nombre), encoding="utf-8") as f:
        texto = f.read()
    for k, v in reemplazos.items():
        texto = texto.replace(k, v)
    assert "__" not in texto.replace("__pycache__", ""), f"placeholder sin reemplazar en {nombre}"
    with open(os.path.join(out_dir, nombre), "w", encoding="utf-8") as f:
        f.write(texto)
    print(f"  renderizado {nombre}")
PY

echo ">> Aplicando manifiestos…"
kubectl apply -f "$RENDER_DIR"

echo ">> Esperando el rollout…"
kubectl -n banca rollout status deployment/banca-api --timeout=300s

echo ">> Esperando la IP pública del LoadBalancer…"
for i in $(seq 1 60); do
  IP="$(kubectl -n banca get svc banca-api -o jsonpath='{.status.loadBalancer.ingress[0].ip}' 2>/dev/null || true)"
  [ -n "$IP" ] && break
  sleep 5
done
echo ">> API disponible en: http://${IP:-<pendiente>}"
echo "$IP" > "$EVIDENCIAS/ip-api.txt"
