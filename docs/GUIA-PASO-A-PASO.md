# Guía paso a paso: cómo se construyó la plataforma

Esta guía explica **cómo se hizo** y **por qué** cada decisión, para que puedas
repetirlo y defenderlo. No es solo una lista de comandos: cada bloque dice qué
logra y qué debes poder explicar.

---

## 0. Idea general

El PDF pide una plataforma para ejecutar una API ya programada, con estas
propiedades:

| Objetivo | Cómo se resuelve aquí |
|---|---|
| 99,9 % y < 500 ms | 3 réplicas, sondas, HPA, PDB, rolling update sin caída |
| RPO ≤ 5 min / RTO ≤ 1 h | PostgreSQL con backups + point-in-time restore probado |
| Datos privados | PostgreSQL sin IP pública, subred delegada, TLS obligatorio |
| Logs sin datos personales | `MASCARAR_DATOS=true` en la API |
| Auditoría | Registro de actividad de Azure → Log Analytics 90 días |
| Costo conocido | Presupuesto como código, etiquetas, política y medidas FinOps |

La regla del curso: **nada se crea a mano** salvo lo que se justifique; todo se
destruye al terminar cada sesión.

---

## 0.1 Estado real de esta ejecución (bitácora honesta)

Esta sección no es teoría: es lo que se ejecutó realmente el 6 de diciembre de
2026 y hasta dónde se llegó.

### Qué se hizo antes de tocar Azure

1. Se leyó el PDF completo (`Caso_A_Cooperativa_Andina.pdf`) y se listaron los
   requisitos.
2. Se descomprimió `proyecto_cooperativa.zip` y se revisó la app:
   `app/app.py`, `app/Dockerfile`, `app/requirements.txt` y
   `scripts/trafico.sh`. **La app no se modificó.**
3. Se decidió la arquitectura: VNet propia, AKS de 2 nodos en zonas, ACR
   privado, PostgreSQL privado, Key Vault con Workload Identity, Log Analytics
   de 90 días, 3 alertas, tablero, política de etiquetas y presupuesto.
4. Se escribieron los módulos de Terraform y los manifiestos de Kubernetes
   **antes** de crear recursos.

### La secuencia exacta que se ejecutó

```bash
# 0) Autenticación y región permitida
az login
az account show
az policy assignment show --name sys.regionrestriction \
  --query "parameters.listOfAllowedLocations.value"
# -> chilecentral, spaincentral, mexicocentral, southafricanord, belgiumcentral

# 1) Estado remoto (una sola vez)
./terraform/bootstrap/00-estado-remoto.sh
# creó rg-coop-andina-tfstate, stcoopandina449a19 y el contenedor tfstate

# 2) Inicializar y validar Terraform
cd terraform/envs/prod
export ARM_ACCESS_KEY=$(az storage account keys list \
  -g rg-coop-andina-tfstate -n stcoopandina449a19 --query "[0].value" -o tsv)
terraform init -backend-config=backend.hcl
terraform validate
terraform plan -var-file=prod.tfvars -out=prod.tfplan

# 3) Primer apply (37 recursos)
terraform apply prod.tfplan
# -> creó red, NSG, DNS privado, ACR, Key Vault, Log Analytics,
#    grupo de acciones, alertas, tablero, política y presupuesto
# -> FALLÓ al crear las identidades administradas (cuota de Entra ID)

# 4) Diagnóstico del bloqueo
az identity create -g rg-coop-andina-prod -n prueba-cuota-id
# BadRequest: The directory object quota limit for the Tenant has been exceeded
az aks create ... --enable-managed-identity
# FailedIdentityOperation: el mismo error

# 5) Ajuste para desplegar todo lo demás
#    se agregó habilitar_aks = false en prod.tfvars y count en los módulos
terraform plan  -var-file=prod.tfvars -out=prod2.tfplan   # 6 recursos
terraform apply prod2.tfplan
# -> PostgreSQL privado, su base, su contraseña en Key Vault y el time_sleep
# -> Apply complete! Resources: 6 added, 0 changed, 0 destroyed.

# 6) Verificación
terraform output
az postgres flexible-server show -g rg-coop-andina-prod -n pg-coop-andina-dtyo65 \
  --query "{estado:state,publico:network.publicNetworkAccess}"
# -> Ready / Disabled
```

### Qué quedó desplegado

| Recurso | Nombre | Estado |
|---|---|---|
| VNet + subredes + NSG | `vnet-coop-andina-dtyo65` | ✅ |
| DNS privado | `private.postgres.database.azure.com` | ✅ |
| ACR Basic sin admin | `acrcoopandinadtyo65` | ✅ (`1.0.0` y `1.0.1`) |
| Key Vault RBAC | `kv-coop-andina-dtyo65` | ✅ |
| PostgreSQL privado | `pg-coop-andina-dtyo65` | ✅ `Ready` |
| Log Analytics 90 días | `log-coop-andina-dtyo65` | ✅ |
| Diagnósticos KV y PostgreSQL | `kv-a-loganalytics`, `pg-a-loganalytics` | ✅ |
| 3 alertas + tablero | `alerta-*`, `dash-coop-andina` | ✅ |
| Defender (contacto + 3 planes) | KeyVaults/Arm/Containers `Standard` | ✅ |
| Política + presupuesto | `coop-andina-exigir-etiquetas`, USD 60 | ✅ |

**39 objetos en el estado de Terraform.** El detalle y el semáforo por requisito
están en [`documento-tecnico.md`](documento-tecnico.md).

### Imagen endurecida y Defender (lo que se completó después)

**Imagen.** `az acr build` no existe en `chilecentral`, así que se construyó en
un ACR temporal de `spaincentral` y se importó con un token de solo lectura:

```bash
# 1) Registro temporal y build (ACR Tasks sí existe en spaincentral)
az group create -n rg-coop-andina-build -l spaincentral \
  --tags centro_costo=AAS8501 entorno=build propietario="Equipo Cooperativa Andina"
az acr create -n acrtempcoopandina -g rg-coop-andina-build -l spaincentral \
  --sku Basic --admin-enabled false
az acr build -r acrtempcoopandina -t banca:1.0.0 -f app/Dockerfile app/

# 2) Token de solo lectura sobre el repositorio banca
az acr scope-map create -r acrtempcoopandina -n pull-banca \
  --repository banca content/read metadata/read
az acr token create -r acrtempcoopandina -n token-import \
  --scope-map pull-banca --status enabled

# 3) Importar al ACR definitivo
az acr import -n acrcoopandinadtyo65 \
  --source acrtempcoopandina.azurecr.io/banca:1.0.0 \
  --username token-import --password <password-del-token> --force
```

Trivy dio **7 HIGH** en `1.0.0`. Se creó `app/Dockerfile.hardened` (solo
`apt-get upgrade`, sin tocar `app.py`), se construyó `1.0.1` y el escaneo quedó
**limpio (0 HIGH/CRITICAL)**. Evidencias: `docs/evidencias/01-trivy-scan.log` y
`01-trivy-scan-1.0.1.log`.

**Defender.** Se agregó el módulo `terraform/modules/defender` con el contacto
de seguridad (`azuregenerico-30@udivirtual.com.bo`, notificaciones al contacto y
a propietarios) y los planes Key Vault, Resource Manager y Containers en
`Standard`. Además se enviaron los diagnósticos de Key Vault (`AuditEvent`) y
PostgreSQL (`PostgreSQLLogs`) a Log Analytics. Evidencia:
`docs/evidencias/11-defender.log`.

**Prueba de recuperación.** Se ejecutó una restauración *point-in-time* real de
PostgreSQL. La primera tentativa la **bloqueó la política de etiquetas**
(`RequestDisallowedByPolicy`) porque `az postgres flexible-server restore` no
copia etiquetas; se repitió por REST incluyendo las 3 etiquetas. El servidor
restaurado quedó `Ready` en **382 s (~6 min 22 s)**, contenía la base `banca` y
luego se eliminó. RTO de la capa de BD: **cumple** el objetivo de ≤ 1 h. Falta
validar el contenido (saldos/transferencias) cuando exista la API. Resultado
completo en `docs/evidencias/12-recuperacion.log`.

### Dónde se detuvo y por qué

**Bloqueo 1 — cuota de Entra ID (impide AKS).** El tenant compartido
`udivirtual.com.bo` no permite crear más objetos de directorio:

```
The directory object quota limit for the Tenant has been exceeded.
```

Sin identidad administrada no hay AKS, ni Workload Identity, ni `AcrPull` con
identidad. No es un error de Terraform: es una cuota que solo puede ampliar el
administrador del tenant. Por eso `habilitar_aks = false`.

**Limitación 2 — ACR Tasks no existe en Chile Central (resuelta).** `az acr
build` falla con `NoRegisteredProviderFound`, pero la imagen se publicó igual
con el ACR temporal + `az acr import`. No es un bloqueo para el requisito.

**Limitación 3 — evaluaciones de Defender (resuelta).** La remediación se aplicó
el 6 de diciembre y el 10 de diciembre el motor ya muestra **15 evaluaciones
`Healthy`**, incluidas las 6 que dependían del proyecto. Las que siguen
`Unhealthy` son recomendaciones adicionales que no exige el PDF (Defender for
Storage/CSPM, private link de ACR/Key Vault, más de un owner) y varias tienen
costo extra.

### Cómo continuar tú mismo

1. **Pedir al administrador del tenant** que amplíe la cuota de objetos de
   Entra ID (o libere objetos).
2. **Activar AKS:** cambiar `habilitar_aks = false` a `true` en
   `terraform/envs/prod/prod.tfvars`, ejecutar `terraform apply` y luego
   `./scripts/02-desplegar-app.sh 1.0.1`.
3. **Ejecutar las pruebas** de resiliencia, HPA y recuperación con los scripts
   `04`, `05` y `06`.
4. **Destruir** con `./scripts/03-destruir.sh` al terminar.
5. Si quieres publicar una imagen nueva sin ACR Tasks, usa Docker local
   (`docker build` + `docker push`) o repite el flujo del ACR temporal.

---

## 1. Preparar la suscripción y las herramientas

```bash
az login
az account show
```

Se trabaja en la suscripción de un integrante (Azure for Students). Verifica la
región permitida:

```bash
az policy assignment show --name sys.regionrestriction \
  --query "parameters.listOfAllowedLocations.value"
```

En este proyecto solo estaba permitida `chilecentral`, así que todo se despliega
allí. **Esto es una limitación real de la suscripción** y va documentada.

Instala las herramientas:

```bash
# Terraform
curl -LO https://releases.hashicorp.com/terraform/1.9.8/terraform_1.9.8_linux_amd64.zip
# kubectl
curl -LO "https://dl.k8s.io/release/$(curl -L -s https://dl.k8s.io/release/stable.txt)/bin/linux/amd64/kubectl"
# trivy
curl -LO https://github.com/aquasecurity/trivy/releases/latest/download/trivy_Linux-64bit.tar.gz
```

> Si usas Windows, puedes ejecutar todo desde WSL. `az` funciona igual.

---

## 2. Repositorio y estado remoto

### 2.1 Por qué estado remoto

Terraform guarda en el **estado** qué recursos creó. Si el estado se pierde,
Terraform no sabe qué existe. Si se sube a Git, cualquiera ve direcciones,
nombres y a veces secretos. Por eso:

- El estado vive en un **Storage Account privado** de Azure.
- El repositorio solo tiene la configuración (`backend.hcl`), no el estado.

```bash
./terraform/bootstrap/00-estado-remoto.sh
```

Crea:

- `rg-coop-andina-tfstate`
- un Storage Account `stcoopandinaXXXXXX`
- el contenedor `tfstate`

El script imprime los datos que van en `terraform/envs/prod/backend.hcl`.

### 2.2 Estructura del repositorio

```
terraform/
  modules/red/       <- módulo propio (lo exige el requisito 1)
  modules/aks/
  ...
  envs/dev/          <- variables + backend de pruebas
  envs/prod/         <- variables + backend de producción
```

Dos entornos con **archivos de variables separados** y **estados separados**,
aunque solo se despliegue `prod`. Así se demuestra que el diseño soporta pruebas
sin tocar producción.

### 2.3 Cómo se autentica Terraform

```bash
export ARM_ACCESS_KEY=$(az storage account keys list \
  -g rg-coop-andina-tfstate -n stcoopandinaXXXXXX --query "[0].value" -o tsv)
```

La llave se lee en el momento y **nunca** se escribe en el repositorio. Para el
proveedor de Azure, Terraform reutiliza la sesión de `az login`.

```bash
cd terraform/envs/prod
terraform init -backend-config=backend.hcl
terraform validate
terraform plan -var-file=prod.tfvars -out=prod.tfplan
```

---

## 3. Red: el módulo propio

Archivo: `terraform/modules/red/main.tf`.

Se crea una VNet `10.20.0.0/16` con dos subredes:

| Subred | CIDR | Para qué |
|---|---|---|
| `snet-aks` | `10.20.1.0/24` | Nodos y pods (Azure CNI: los pods reciben IP de la subred) |
| `snet-db` | `10.20.2.0/24` | Delegada a `Microsoft.DBforPostgreSQL/flexibleServers` |

### 3.1 Reglas de los NSG (esto lo preguntan en la defensa)

**NSG del clúster** (`nsg-aks`):

| Prioridad | Regla | Qué permite y por qué |
|---|---|---|
| 100 | `permitir-api-publica` | TCP 8080 desde Internet. La API se publica con un LoadBalancer. En producción el WAF iría delante; aquí no se despliega WAF por indicación del PDF. |
| 110 | `permitir-sondas-balanceador` | Todo el tráfico desde `AzureLoadBalancer`, para las sondas de salud. Sin esto el LB marca los pods como caídos. |
| 120 | `permitir-trafico-interno-vnet` | Tráfico interno de la VNet: API server, kubelet, DNS, pods. AKS lo necesita para funcionar. |
| 4096 | `denegar-resto-entrante` | Deniega todo lo demás. Es el "default deny". |

Los NSG tienen reglas de salida por defecto (Allow), porque AKS necesita salir a
varios endpoints de Microsoft (ACR, Key Vault, monitoreo, actualizaciones). Se
documenta como decisión: restringir la salida de AKS requiere una lista larga de
FQDN y es frágil; el riesgo se controla con identidades y RBAC.

**NSG de la base de datos** (`nsg-db`):

| Prioridad | Regla | Qué permite y por qué |
|---|---|---|
| 100 | `permitir-postgres-desde-aks` | TCP 5432 **solo** desde `10.20.1.0/24` (subred AKS). |
| 4096 | `denegar-internet-entrante` | Ningún tráfico desde Internet. |

### 3.2 DNS privado

`azurerm_private_dns_zone` con nombre `private.postgres.database.azure.com`,
vinculado a la VNet. PostgreSQL Flexible Server registra ahí su nombre. La API
resuelve `<servidor>.private.postgres.database.azure.com` **dentro** de la VNet;
desde Internet ese nombre no resuelve.

> **Cómo demostrarlo:** desde tu PC, `nslookup <servidor>.private.postgres.database.azure.com`
> falla. Desde un pod dentro de AKS, resuelve y `nc -vz` al 5432 funciona.

---

## 4. Seguridad: Key Vault + identidad administrada

Archivo: `terraform/modules/seguridad/main.tf`.

- `azurerm_key_vault` con **RBAC** (no *access policies*), `purge_protection_enabled = true`.
- `azurerm_user_assigned_identity` `id-api-...`: la identidad que usará el pod.
- Rol **Key Vault Secrets User** para esa identidad: solo leer secretos.
- Rol **Key Vault Secrets Officer** para quien ejecuta Terraform: puede escribir el secreto.

La contraseña de PostgreSQL **no está en ningún `.tfvars`**:

1. `random_password` la genera.
2. `azurerm_key_vault_secret` la guarda en Key Vault.
3. Terraform la pasa al servidor PostgreSQL al crearlo.

El `time_sleep` de 60 s existe porque las asignaciones RBAC tardan en propagarse
al plano de datos; sin esa espera, escribir el secreto puede fallar con 403.

### 4.1 Cómo llega el secreto a la API (Workload Identity)

No se usa un `Secret` de Kubernetes. Se usa el **CSI driver de Key Vault**:

1. AKS tiene `workload_identity_enabled = true` y `key_vault_secrets_provider`.
2. El `ServiceAccount banca/api` tiene la etiqueta
   `azure.workload.identity/use: "true"` y la anotación con el `client-id` de la UAMI.
3. Un `azurerm_federated_identity_credential` confía en el emisor OIDC del clúster
   para el sujeto `system:serviceaccount:banca:api`.
4. El `SecretProviderClass` le dice al CSI driver: "lee el secreto `db-password`
   del Key Vault X usando el client ID Y".
5. El pod monta `/mnt/secretos/db-password`; la API lo lee con `DB_PASSWORD_FILE`.

Ventaja: no hay contraseña en el repositorio, ni en los manifiestos, ni en
variables de entorno del pod, ni en un Secret de Kubernetes.

---

## 5. PostgreSQL privado

Archivo: `terraform/modules/postgres/main.tf`.

- `B_Standard_B1ms`, 32 GB, PostgreSQL 16 (lo más económico).
- `public_network_access_enabled = false`.
- `delegated_subnet_id` a `snet-db` y `private_dns_zone_id`.
- `require_secure_transport = on` → la conexión viaja cifrada; la API usa
  `DB_SSLMODE=require`.
- `backup_retention_days = 7`.
- `geo_redundant_backup_enabled = false` porque Chile Central no lo soporta en
  esta suscripción (limitación documentada).

**Qué demostrar:** una conexión desde Internet falla; desde un pod de AKS
funciona. En la evidencia se muestra con `nslookup`/`nc` o con `psql`.

---

## 6. ACR y AKS

### 6.1 Registro privado

`terraform/modules/acr`:

- `admin_enabled = false` (sin usuario/contraseña de administrador).
- El clúster obtiene `AcrPull` con su **kubelet identity**.
- El ACR es privado; solo se puede descargar con identidad de Azure.

> **Importante — cómo se publica la imagen en Chile Central:** `az acr build`
> (ACR Tasks) **no está disponible** en `chilecentral`; devuelve
> `NoRegisteredProviderFound` para `registries/listBuildSourceUploadUrl`.
> Construye con Docker en tu máquina y haz `docker push`, o usa un pipeline de
> CI/CD. También puedes construir en un ACR temporal de `spaincentral` y luego
> `az acr import`, pero necesitas dar `AcrPull`/`AcrPush` a tu usuario en ambos
> registros (el intento sin ese permiso devolvió 401). El ACR del proyecto se
> crea igual y cumple el requisito de "privado sin admin"; lo que falta es subir
> la imagen.

### 6.2 Clúster

`terraform/modules/aks`:

- **2 nodos** `Standard_D2s_v3` en `zones = ["1","2"]` → cada nodo en una zona
  distinta (requisito 3).
- Identidad **UserAssigned** creada antes del clúster, con `Network Contributor`
  sobre la subred. Sin ese permiso, AKS no puede unirse a la VNet.
- `oidc_issuer_enabled` + `workload_identity_enabled` para el CSI de Key Vault.
- `oms_agent` → Container Insights envía logs y métricas a Log Analytics.
- `maintenance_window` domingo 03:00–05:00: los mantenimientos no caen en horario
  de atención.
- `sku_tier = "Free"`: el plano de control no se cobra.

> **Zonas:** si la suscripción no permitiera zonas en la región, el apply fallaría
> al crear el node pool. En ese caso se documenta la limitación y se usan 2 nodos
> regionales. En Chile Central sí están disponibles.

---

## 7. Manifiestos de Kubernetes

Los archivos de `k8s/` son plantillas con `__PLACEHOLDERS__`. El script
`02-desplegar-app.sh` los renderiza con los valores de `terraform output`.

### 7.1 Resiliencia

| Elemento | Qué hace |
|---|---|
| `replicas: 3` | Tolera la caída de un pod y sigue atendiendo. |
| `topologySpreadConstraints` | Reparte pods entre zonas y nodos. |
| `startupProbe` / `livenessProbe` / `readinessProbe` | No manda tráfico a un pod que aún arranca o que está colgado. |
| `requests` / `limits` | 200m/128Mi y 500m/384Mi: el HPA y el scheduler toman decisiones reales. |
| `PodDisruptionBudget minAvailable: 2` | Un `drain` no puede dejar el servicio con menos de 2 pods. |
| `maxUnavailable: 0` + `maxSurge: 1` | Rolling update sin cortar el servicio. |
| `preStop sleep 10` + `terminationGracePeriodSeconds: 40` | El pod termina las peticiones en curso antes de morir. |
| `securityContext` | No root, sin privilegios, `readOnlyRootFilesystem`, `drop ALL`. |

### 7.2 HPA

`minReplicas: 3`, `maxReplicas: 8`, objetivo 60 % de CPU.

**Por qué esos valores:** cada pod pide 200m de CPU; 8 pods × 200m = 1,6 vCPU,
debajo de los 4 vCPU de los 2 nodos. Así el HPA nunca pide más de lo que el
clúster puede dar. El mínimo de 3 mantiene el SLO si cae un nodo o un pod.

---

## 8. Monitoreo

`terraform/modules/observabilidad` + `monitoreo`:

- **Log Analytics** con retención de **90 días** y tope diario de 1 GB
  (control de gasto).
- **Registro de actividad** de la suscripción (quién creó/cambió/borró recursos)
  enviado al workspace.
- **3 alertas por correo**:
  1. Errores de la API > 3 en 5 min (afecta al socio).
  2. Latencia p95 > 500 ms (afecta al socio y rompe el SLO).
  3. Eventos de Kubernetes (`BackOff`, `Unhealthy`, `FailedScheduling`).
- **Tablero** con 6 paneles: tráfico, errores, p95, SLO, CPU de nodos y réplicas.

Consultas KQL de ejemplo:

```kusto
// Tráfico
ContainerLogV2
| where ContainerName =~ "api"
| extend d = parse_json(LogMessage)
| where tostring(d.evento) in ("consulta_saldo","transferencia_realizada","transferencia_rechazada")
| summarize Peticiones = count() by bin(TimeGenerated, 5m)
| render timechart

// Logs de la API sin datos completos (MASCARAR_DATOS=true)
ContainerLogV2
| where ContainerName =~ "api"
| take 20

// Auditoría: quién hizo cambios en los recursos
AzureActivity
| where OperationNameValue has "write" or OperationNameValue has "delete"
| project TimeGenerated, Caller, OperationNameValue, ResourceGroup, ResourceId
| order by TimeGenerated desc
```

---

## 9. Gobernanza y costos

`terraform/modules/gobernanza`:

- **Etiquetas** `centro_costo`, `entorno`, `propietario` en todos los recursos.
- **Política propia** que **deniega** recursos sin esas 3 etiquetas (modo
  `Indexed`, para no bloquear tipos que no soportan etiquetas).
- **Presupuesto** mensual de USD 60 con avisos al 50 %, 80 % y 100 %.

**Cómo probar la política:**

```bash
az storage account create -g rg-coop-andina-prod -n probandoetiquetas123 \
  -l chilecentral --sku Standard_LRS
# Error: RequestDisallowedByPolicy ... tags['centro_costo'] ...
```

**Medidas de ahorro** (detalle en `docs/costos.md`):

1. AKS gratis (plano de control) + nodos apagados al destruir.
2. PostgreSQL Burstable B1ms y 32 GB.
3. ACR Basic.
4. Log Analytics con tope diario de 1 GB y retención de 90 días (solo lo exigido).
5. `terraform destroy` al final de cada sesión.

---

## 10. Pruebas de la defensa

### 10.1 Resiliencia (requisito 7)

```bash
./scripts/04-pruebas-resiliencia.sh <IP> 1.0.1
```

Hace, con tráfico corriendo:

1. `kubectl delete pod` → Kubernetes crea otro; el PDB garantiza mínimo 2.
2. `kubectl drain <nodo>` → los pods se mueven al otro nodo; `uncordon` al final.
3. `kubectl set image ...:1.0.1` → rolling update con `maxUnavailable: 0`.

El script termina mostrando la disponibilidad observada por `trafico.sh`.

### 10.2 Autoescalado (requisito 8)

```bash
./scripts/05-pruebas-hpa.sh <IP> 40 300
```

Muestra `kubectl get hpa` cada 30 s: las réplicas suben y, al parar el tráfico,
bajan al mínimo.

### 10.3 Recuperación (requisito 12)

```bash
./scripts/06-prueba-recuperacion.sh <IP>
```

1. Guarda transferencias y suma de saldos.
2. `az postgres flexible-server restore` crea un **servidor nuevo** con otra
   dirección (point-in-time).
3. Cambia `DB_HOST` del ConfigMap y reinicia la API.
4. Compara suma de saldos (debe ser idéntica) y transferencias perdidas.
5. Vuelve al servidor original, borra el restaurado y verifica `terraform plan`.

Los tiempos quedan en `docs/evidencias/06-recuperacion.log`.

### 10.4 Destruir

```bash
./scripts/03-destruir.sh
```

---

## 11. Errores típicos y cómo se resolvieron

| Síntoma | Causa | Solución |
|---|---|---|
| `RequestDisallowedByPolicy` al crear recursos | Región no permitida | Usar `chilecentral` (o la región permitida por la suscripción). |
| `403` al escribir el secreto en Key Vault | RBAC tarda en propagarse | Esperar 60 s (`time_sleep`) o reintentar. |
| Pods en `ImagePullBackOff` | Falta `AcrPull` para la kubelet identity | Verificar la asignación de rol del módulo AKS. |
| `terraform destroy` falla en el Resource Group | Quedan recursos | `prevent_deletion_if_contains_resources = false` y destruir en orden. |
| El HPA no escala | Sin `metrics-server` o sin `requests` | AKS trae metrics-server; los `requests` están definidos. |
| La API no conecta a PostgreSQL | DNS privado o NSG | Verificar el vínculo de la zona DNS y la regla 5432 desde la subred AKS. |
| `az acr build` falla con `NoRegisteredProviderFound` | ACR Tasks no existe en `chilecentral` | Construir con Docker local y `docker push`, o usar un ACR temporal en `spaincentral` + `az acr import`. |
| `az identity create` o `az aks create` falla con `directory object quota` | Cuota de objetos de Entra ID del tenant agotada | Pedir ampliación al administrador del tenant; mientras tanto `habilitar_aks = false`. |
