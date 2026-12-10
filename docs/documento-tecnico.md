# Documento técnico: qué se cumplió y qué quedó bloqueado

## 1. Datos de la ejecución

| Dato | Valor |
|---|---|
| Fecha | 6 de diciembre de 2026 |
| Suscripción | `Azure for Students` — `110a3927-93dd-4483-99de-e024117bb5b8` |
| Tenant | `udivirtual.com.bo` — `7065205a-96c9-4ea7-9e10-aca31cebef9a` |
| Usuario | `azuregenerico-30@udivirtual.com.bo` (Owner) |
| Región | `chilecentral` (impuesta por la política `sys.regionrestriction`) |
| Grupo de recursos | `rg-coop-andina-prod` |
| Prefijo generado | `coop-andina-dtyo65` |

## 2. Estado de cada requisito

Leyenda: **✅ cumplido** · **⚠️ parcial** · **❌ bloqueado**

| # | Requisito del enunciado | Estado | Evidencia / motivo |
|---|---|---|---|
| 1 | Infraestructura 100 % Terraform, módulo propio, repo Git, variables dev/prod, estado y secretos fuera del repo | ✅ | 39 objetos en el estado remoto; módulo `red` propio; `envs/dev` y `envs/prod` con estados y tfvars separados; `.gitignore` excluye estado, plan y secretos. Evidencia: `docs/evidencias/05-terraform-outputs.txt` |
| 2 | AKS con 2 nodos en zonas distintas | ❌ | Bloqueado por cuota de objetos de Entra ID del tenant. Código completo en `terraform/modules/aks`; se activa con `habilitar_aks = true`. |
| 3 | ACR privado sin usuario administrador | ✅ | `acrcoopandinadtyo65` con `admin_enabled=false` y SKU Basic. Publica las imágenes `banca:1.0.0` y `banca:1.0.1`. ACR Tasks no existe en `chilecentral`, así que se construyó en un ACR temporal de `spaincentral` y se importó con un token de solo lectura. Ver §4.2 y §5.1. |
| 4 | PostgreSQL privado | ✅ | `pg-coop-andina-dtyo65`, `B_Standard_B1ms`, PG 16, 32 GB, `publicNetworkAccess=Disabled`, subred delegada `snet-db`, zona DNS privada vinculada. Desde Internet el nombre no resuelve. Evidencia: `06-postgres-privado.log` |
| 5 | Key Vault con RBAC de mínimo privilegio | ✅ | `kv-coop-andina-dtyo65`: RBAC, purge protection, soft-delete 7 días. El usuario de Terraform tiene `Key Vault Secrets Officer`; la UAMI de la API tendría solo `Secrets User`. Evidencia: `07-acr-keyvault.log` |
| 6 | 3 réplicas, sondas, límites, PDB y rolling update | ❌ | Manifiestos completos en `k8s/`; no hay clúster donde aplicarlos. |
| 7 | HPA | ❌ | Manifiesto `k8s/06-hpa.yaml` listo; sin clúster. |
| 8 | Defender for Cloud con ≥ 3 correcciones | ✅ | **Verificado:** 15 evaluaciones en `Healthy`, incluidas las 6 corregidas por este proyecto: notificación de alertas graves al contacto, contacto de seguridad con correo, notificación al propietario, Defender for Resource Manager, Defender for Containers, Defender for Key Vault y diagnóstico de Key Vault. También están `Healthy` purge protection, soft-delete y RBAC de Key Vault. Evidencia: `docs/evidencias/11-defender.log`. |
| 9 | Tablero + 3 alertas por correo | ⚠️ | Creados `dash-coop-andina` y las 3 alertas con el grupo de acciones `ag-coop-andina-dtyo65` hacia `azuregenerico-30@udivirtual.com.bo`. Las alertas están habilitadas, pero no tendrán datos hasta que exista AKS. Evidencia: `10-gobernanza-observabilidad.log` |
| 10 | Logs sin datos personales + Activity Log 90 días | ⚠️ | Log Analytics con retención de 90 días y diagnóstico del Registro de actividad configurado. La API tiene `MASCARAR_DATOS=true`, pero no está ejecutándose. |
| 11 | Prueba real de recuperación RTO ≤ 1 h / RPO ≤ 5 min | ⚠️ | **Restauración PITR real ejecutada:** servidor `pg-coop-andina-dtyo65-restore` creado con las 3 etiquetas, `Ready` en **382 s (~6 min 22 s)**, con la base `banca` presente y `publicNetworkAccess=Disabled`; luego eliminado. RTO de la capa de BD: **cumple** (≤ 1 h). La primera tentativa fue rechazada por la política de etiquetas (`RequestDisallowedByPolicy`), lo que se corrigió pasando las etiquetas por REST. **Pendiente:** validar el contenido (suma de saldos/transferencias) porque la API no está desplegada por el bloqueo de AKS. Evidencia: `docs/evidencias/12-recuperacion.log`. |
| 12 | Etiquetas + política + presupuesto como código | ✅ | Etiquetas en todos los recursos; política `coop-andina-exigir-etiquetas` que **deniega** recursos sin las 3 etiquetas (probada con un Storage Account real, rechazado); presupuesto `presupuesto-coop-andina` de USD 60 con avisos al 50/80/100 %. Evidencia: `09-politica-etiquetas.log` |
| 13 | Diseño de VPN, WAF y MFA/SSO (sin desplegar) | ✅ | `docs/seguridad-perimetral.md` con topología, componentes, reglas y costos. |
| 14 | Destruir al final y dejar README para recrear | ⚠️ | `scripts/03-destruir.sh` y `README.md` listos. La plataforma sigue encendida para que puedas revisarla; se destruye con un comando. |

## 3. Qué quedó realmente desplegado

| Recurso | Nombre | Estado |
|---|---|---|
| VNet `10.20.0.0/16` + subredes + NSG | `vnet-coop-andina-dtyo65` | ✅ |
| DNS privado PostgreSQL | `private.postgres.database.azure.com` | ✅ |
| ACR Basic sin admin | `acrcoopandinadtyo65` | ✅ (imágenes `1.0.0` y `1.0.1`) |
| Key Vault RBAC | `kv-coop-andina-dtyo65` | ✅ (con el secreto `db-password`) |
| PostgreSQL privado | `pg-coop-andina-dtyo65` | ✅ `Ready` |
| Log Analytics 90 días | `log-coop-andina-dtyo65` | ✅ |
| Diagnósticos KV y PostgreSQL | `kv-a-loganalytics`, `pg-a-loganalytics` | ✅ |
| Grupo de acciones por correo | `ag-coop-andina-dtyo65` | ✅ |
| 3 alertas | `alerta-errores-api`, `-latencia-p95`, `-disponibilidad-pods` | ✅ |
| Tablero | `dash-coop-andina` | ✅ |
| Defender: contacto + 3 planes | contacto `default`, planes KeyVaults/Arm/Containers | ✅ |
| Política de etiquetas | `coop-andina-exigir-etiquetas` | ✅ (deny probado) |
| Presupuesto USD 60 | `presupuesto-coop-andina` | ✅ |
| Estado remoto | `stcoopandina449a19/tfstate` | ✅ |

**Total: 39 objetos en el estado de Terraform.**

## 4. Bloqueos externos y limitaciones

### 4.1 Cuota de objetos de Entra ID (único bloqueo que impide AKS)

```
The directory object quota limit for the Tenant has been exceeded.
Please ask your administrator to increase the quota limit or delete objects...
```

Se comprobó de tres formas: `az identity create`, `az aks create` y el propio
`terraform apply`. Las tres devuelven el mismo error. El tenant es compartido
(`udivirtual.com.bo`) y su directorio está lleno; la cuenta no tiene apps
propias que borrar (`az ad app list --show-mine` = 0).

**Consecuencia:** no se puede crear ninguna identidad administrada, y AKS la
necesita para el plano de control, para bajar imágenes del ACR y para Workload
Identity. Por eso se dejó `habilitar_aks = false`.

### 4.2 ACR Tasks no existe en Chile Central (limitación, ya resuelta)

```
No registered resource provider found for location 'chilecentral'
for type 'registries/listBuildSourceUploadUrl'.
```

`az acr build` (ACR Tasks) no está soportado en `chilecentral`. **Solución
aplicada:** se construyó en un ACR temporal (`acrtempcoopandina`, en
`spaincentral`), se creó un *scope map* de solo lectura y un token, y se importó
al ACR definitivo con `az acr import`. Las imágenes **`banca:1.0.0`** y
**`banca:1.0.1`** ya están en `acrcoopandinadtyo65`.

La `1.0.0` (Dockerfile entregado) tenía **7 vulnerabilidades HIGH** detectadas
por Trivy; la `1.0.1`, construida con `app/Dockerfile.hardened` (solo actualiza
paquetes del SO, sin tocar `app.py`), quedó **sin hallazgos HIGH/CRITICAL**.
Evidencias: `docs/evidencias/01-trivy-scan.log` y
`docs/evidencias/01-trivy-scan-1.0.1.log`.

### 4.3 Evaluaciones de Defender (resuelto)

La configuración se aplicó el 6 de diciembre y el motor de evaluación tardó en
refrescarse. **El 10 de diciembre ya muestra 15 evaluaciones `Healthy`**,
incluidas las 6 que dependían de este proyecto (contacto, notificaciones,
planes de Resource Manager/Containers/Key Vault y diagnóstico de Key Vault).
Quedan `Unhealthy` recomendaciones adicionales que no son requisito del PDF
(Defender for Storage/CSPM, private link de ACR/Key Vault, más de un owner en la
suscripción, autenticación solo Entra en PostgreSQL), algunas con costo extra.

## 5. Cómo completar la plataforma (fase 2)

### 5.1 Construir y publicar nuevas imágenes

Las imágenes actuales ya están en el ACR. Para publicar una versión nueva:

**Opción A — Docker local (la más simple):**

```bash
az acr login -n acrcoopandinadtyo65
docker build -t acrcoopandinadtyo65.azurecr.io/banca:1.0.2 -f app/Dockerfile.hardened app/
docker push acrcoopandinadtyo65.azurecr.io/banca:1.0.2
trivy image --severity HIGH,CRITICAL --ignore-unfixed \
  acrcoopandinadtyo65.azurecr.io/banca:1.0.2
```

**Opción B — ACR temporal en una región con Tasks (la que se usó aquí):**

```bash
az group create -n rg-coop-andina-build -l spaincentral \
  --tags centro_costo=AAS8501 entorno=build propietario="Equipo Cooperativa Andina"
az acr create -n acrtempcoopandina -g rg-coop-andina-build -l spaincentral \
  --sku Basic --admin-enabled false
az acr build -r acrtempcoopandina -t banca:1.0.2 -f app/Dockerfile.hardened app/

# Token de solo lectura sobre el repositorio banca:
az acr scope-map create -r acrtempcoopandina -n pull-banca \
  --repository banca content/read metadata/read
az acr token create -r acrtempcoopandina -n token-import \
  --scope-map pull-banca --status enabled

az acr import -n acrcoopandinadtyo65 \
  --source acrtempcoopandina.azurecr.io/banca:1.0.2 \
  --username token-import --password <password-del-token> --force

# Limpiar el registro temporal para no pagar de más:
az group delete -n rg-coop-andina-build --yes
```

**Opción C — pipeline de CI/CD** (GitHub Actions, Azure DevOps) que construya y
haga `docker push` con un service connection. Es la forma recomendada en
producción.

### 5.2 Activar AKS cuando haya cuota

Cuando el administrador del tenant amplíe la cuota (o libere objetos):

```bash
cd terraform/envs/prod
# 1. Cambiar habilitar_aks = false  ->  true  en prod.tfvars
export ARM_ACCESS_KEY=$(az storage account keys list \
  -g rg-coop-andina-tfstate -n stcoopandina449a19 --query "[0].value" -o tsv)
terraform plan -var-file=prod.tfvars -out=prod-aks.tfplan
terraform apply prod-aks.tfplan
cd ../../..
./scripts/02-desplegar-app.sh 1.0.0
```

Ese único cambio crea la UAMI de la API, la UAMI del plano de control, el
clúster de 2 nodos en zonas 1 y 2, la federación de Workload Identity, el rol
`AcrPull` y el `Network Contributor`. Los manifiestos de `k8s/` ya están
preparados para renderizarse con esos valores.

### 5.3 Defender for Cloud

Ya quedó aplicado como código en `terraform/modules/defender` y en los módulos
`seguridad` y `postgres`:

| Corrección | Cómo se aplica | Recurso |
|---|---|---|
| Contacto de seguridad con correo | `azurerm_security_center_contact` | `azuregenerico-30@udivirtual.com.bo` |
| Notificación de alertas graves al contacto | `alert_notifications = true` | contacto `default` |
| Notificación de alertas graves a propietarios | `alerts_to_admins = true` | contacto `default` |
| Defender for Key Vault | plan `Standard` | `pricings/KeyVaults` |
| Defender for Resource Manager | plan `Standard` | `pricings/Arm` |
| Defender for Containers | plan `Standard` | `pricings/Containers` |
| Auditoría de Key Vault | diagnóstico `AuditEvent` | `kv-a-loganalytics` |
| Logs de PostgreSQL | diagnóstico `PostgreSQLLogs` | `pg-a-loganalytics` |

Con AKS y VMs desplegados se pueden aplicar correcciones adicionales (MFA para
cuentas privilegiadas, restricción de acceso público, cifrado de discos,
diagnóstico del clúster). Registrar capturas en `docs/evidencias/`.

## 6. Qué se aprendió (para la defensa)

1. **La región es una restricción de diseño, no un detalle.** La política de la
   suscripción obligó a `chilecentral`, y eso a su vez limitó ACR Tasks.
2. **El estado remoto evita desastres.** Todo el trabajo quedó en el Storage
   Account aunque el `apply` fallara a mitad de camino.
3. **Las cuotas del tenant son un bloqueo real.** No se resuelven con código:
   requieren al administrador de Entra ID.
4. **Separar la infraestructura en módulos permitió desplegar el 80 % aunque
   AKS fallara.** El único cambio necesario fue `habilitar_aks`.
5. **La seguridad se demuestra, no se declara:** la política de etiquetas se
   probó creando un recurso que fue rechazado; la privacidad de PostgreSQL se
   probó con la resolución DNS desde fuera de la VNet.
6. **La política de etiquetas también protege las operaciones de recuperación:**
   la primera restauración PITR fue rechazada porque el comando de Azure no
   copia etiquetas. Se corrigió haciendo la restauración por REST con las
   etiquetas incluidas. Una política estricta obliga a que hasta el DR sea
   trazable.
7. **El ACR privado se puede llenar sin ACR Tasks:** construir en otra región y
   usar `az acr import` con un token de solo lectura es una alternativa válida
   cuando la región no soporta Tasks.
8. **Endurecer el SO elimina la deuda de la imagen:** actualizar paquetes del
   base redujo 7 HIGH a 0 sin tocar una línea de la aplicación.
