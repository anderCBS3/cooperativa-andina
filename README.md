# Banca digital Cooperativa Andina — AAS8501 Caso A

Plataforma en Azure que ejecuta la API de banca del proyecto final: AKS con 2 nodos
en zonas distintas, PostgreSQL privado, Key Vault, monitoreo, alertas, políticas y
presupuesto. **Toda la infraestructura se crea con Terraform.**

> **Estado real al 7 de diciembre de 2026 (importante):**
>
> - ✅ Desplegado y funcionando: red propia con NSG y DNS privado, ACR privado
>   sin admin **con las imágenes `banca:1.0.0` y `banca:1.0.1`**, Key Vault con
>   RBAC, **PostgreSQL privado `Ready`**, Log Analytics con 90 días, 3 alertas
>   por correo, tablero, política de etiquetas (probada), presupuesto de USD 60
>   y **Defender for Cloud** (contacto, notificaciones y planes Key Vault,
>   Resource Manager y Containers) con diagnósticos de Key Vault y PostgreSQL.
>   Son **39 objetos** en el estado remoto.
> - ✅ **Imagen endurecida:** `1.0.0` tenía 7 HIGH; `1.0.1` (Dockerfile
>   endurecido, sin tocar `app.py`) quedó con **0 HIGH/CRITICAL**.
> - ✅ **Prueba de recuperación PITR:** restauración real de PostgreSQL en
>   **382 s (~6 min 22 s)**, con la base `banca` presente y el servidor temporal
>   eliminado. Validación de contenido pendiente sin la API.
> - ❌ **AKS no se pudo crear**: el tenant `udivirtual.com.bo` tiene agotada la
>   cuota de objetos de Entra ID (`The directory object quota limit for the
>   Tenant has been exceeded`). Sin identidad administrada no hay AKS ni
>   Workload Identity.
> - ✅ **Defender for Cloud verificado:** 15 evaluaciones en `Healthy`, incluidas
>   las 6 corregidas por el proyecto (contacto, notificaciones y planes Key Vault,
>   Resource Manager y Containers). Ver `docs/evidencias/11-defender.log`.
> - El código de AKS está completo y se activa con `habilitar_aks = true` cuando
>   el administrador del tenant amplíe la cuota.
>
> Bitácora completa: [`docs/GUIA-PASO-A-PASO.md`](docs/GUIA-PASO-A-PASO.md).
> Semáforo por requisito: [`docs/documento-tecnico.md`](docs/documento-tecnico.md).

```
.
├── app/                     API entregada por el docente (no se modifica)
├── k8s/                     Manifiestos de Kubernetes (plantillas con __PLACEHOLDERS__)
├── scripts/                 Construcción, despliegue, pruebas y destrucción
├── terraform/
│   ├── bootstrap/           Crea el Storage Account del estado remoto (una vez)
│   ├── modules/
│   │   ├── red/             Módulo propio: VNet, subredes, NSG, DNS privado
│   │   ├── acr/             Registro privado sin usuario administrador
│   │   ├── aks/             Clúster, identidades, Container Insights
│   │   ├── postgres/        PostgreSQL Flexible privado + secreto en Key Vault
│   │   ├── seguridad/       Key Vault + identidad administrada de la API
│   │   ├── observabilidad/  Log Analytics 90 días + grupo de acciones
│   │   ├── monitoreo/       3 alertas + tablero
│   │   └── gobernanza/      Política de etiquetas + presupuesto
│   └── envs/
│       ├── dev/             Variables y estado de pruebas (no se despliega)
│       └── prod/            Variables y estado de producción
└── docs/                    Guía, arquitectura, documento técnico y evidencias
```

## Requisitos previos

| Herramienta | Para qué |
|---|---|
| Azure CLI (`az`) | Autenticarse y operar Azure |
| Terraform >= 1.6 | Crear la infraestructura |
| `kubectl` | Desplegar y operar la API en AKS |
| `trivy` | Escanear la imagen antes de desplegarla |
| `git` | Repositorio |

```bash
az login
az account show          # debe mostrar "Azure for Students"
```

> La suscripción tiene la política `sys.regionrestriction`, que solo permite
> `chilecentral`, `spaincentral`, `mexicocentral`, `southafricanord` y
> `belgiumcentral`. El proyecto usa **chilecentral**.

## 1. Crear el estado remoto (una sola vez)

```bash
./terraform/bootstrap/00-estado-remoto.sh
```

Imprime el nombre del Storage Account. Cópielo en
`terraform/envs/prod/backend.hcl` y `terraform/envs/dev/backend.hcl`
(la plantilla ya trae los valores de este despliegue).

El estado y los secretos **no** están en el repositorio: `.gitignore` excluye
`*.tfstate`, `*.tfplan`, `terraform.tfvars` y `k8s/rendered/`.

## 2. Crear la plataforma

```bash
cd terraform/envs/prod
export ARM_ACCESS_KEY=$(az storage account keys list \
  -g rg-coop-andina-tfstate -n <STORAGE_ACCOUNT> --query "[0].value" -o tsv)

terraform init -backend-config=backend.hcl
terraform plan  -var-file=prod.tfvars -out=prod.tfplan
terraform apply prod.tfplan
```

Tarda ~20 minutos (AKS y PostgreSQL son los más lentos). Al final:

```bash
terraform output
```

## 3. Construir y escanear la imagen

```bash
./scripts/01-construir-imagen.sh 1.0.1
```

- **ACR Tasks no está disponible en `chilecentral`**, así que `az acr build`
  falla. El script usa Docker local si está instalado (`docker build` +
  `docker push`); si no hay Docker, explica la alternativa.
- Alternativa usada en este proyecto: construir en un ACR temporal de
  `spaincentral` con `az acr build`, crear un token de solo lectura y hacer
  `az acr import` al ACR definitivo (ver `docs/documento-tecnico.md` §5.1).
- Trivy escanea la imagen buscando vulnerabilidades HIGH/CRITICAL.
- Si el escaneo falla, el script se detiene y no se despliega.
- **Resultado real:** `banca:1.0.0` (Dockerfile entregado) → 7 HIGH;
  `banca:1.0.1` (`app/Dockerfile.hardened`, sin tocar `app.py`) → 0
  HIGH/CRITICAL. Evidencias en `docs/evidencias/01-trivy-scan*.log`.

## 4. Desplegar la API

```bash
./scripts/02-desplegar-app.sh 1.0.1
```

Renderiza los manifiestos con los valores de Terraform (FQDN de PostgreSQL,
client ID de la identidad, nombre del Key Vault) y aplica:

- 3 réplicas con `topologySpreadConstraints` entre zonas y nodos.
- Sondas de vida (`/health`) y disponibilidad (`/ready`).
- Límites y peticiones de CPU/memoria.
- `PodDisruptionBudget` de mínimo 2 réplicas.
- HPA de 3 a 8 réplicas por CPU al 60 %.
- La contraseña se monta desde Key Vault en `/mnt/secretos/db-password`
  mediante Workload Identity (no hay Secret de Kubernetes con la clave).

Al terminar imprime la IP pública. Verifique:

```bash
curl http://<IP>/health
curl -X POST "http://<IP>/cuentas/demo?n=20"
./scripts/trafico.sh <IP> 2
```

## 5. Pruebas de la defensa

```bash
./scripts/04-pruebas-resiliencia.sh <IP> 1.0.1   # pod, drain, rolling update
./scripts/05-pruebas-hpa.sh <IP> 40 300          # autoescalado
./scripts/06-prueba-recuperacion.sh <IP>         # restore + RTO/RPO
```

Las salidas quedan en `docs/evidencias/`.

## 6. Destruir

```bash
./scripts/03-destruir.sh
```

El Key Vault queda en *soft-delete* 7 días por `purge_protection_enabled = true`;
el sufijo aleatorio del nombre evita conflictos en la siguiente creación.
El Storage Account del estado **no** se destruye (es el historial de Terraform).

## Costos

El detalle está en [`docs/costos.md`](docs/costos.md). Resumen: ~USD 4–6/día con
la plataforma encendida. El presupuesto definido como código es de USD 60/mes con
avisos al 50 %, 80 % y 100 %.

## Documentación

- [`docs/GUIA-PASO-A-PASO.md`](docs/GUIA-PASO-A-PASO.md): guía explicada desde cero.
- [`docs/arquitectura.md`](docs/arquitectura.md): diagrama y decisiones.
- [`docs/documento-tecnico.md`](docs/documento-tecnico.md): los 14 requisitos con evidencia.
- [`docs/plan-recuperacion.md`](docs/plan-recuperacion.md): RTO/RPO y prueba real.
- [`docs/seguridad-perimetral.md`](docs/seguridad-perimetral.md): VPN, WAF y MFA/SSO (diseño).
- [`docs/costos.md`](docs/costos.md): precios, medidas de ahorro y FinOps.
