# Arquitectura de la plataforma

## 1. Vista general

```
                              Internet
                                 │  TCP 80 (HTTP)
                                 ▼
                    ┌────────────────────────┐
                    │  LoadBalancer de Azure │  IP pública (solo si AKS existe)
                    └───────────┬────────────┘
                                │ TCP 8080
        ┌───────────────────────▼────────────────────────┐
        │  AKS  aks-coop-andina-<sufijo>                 │
        │  ┌──────────┐ ┌──────────┐ ┌──────────┐        │
        │  │ pod API  │ │ pod API  │ │ pod API  │  3 réplicas
        │  └────┬─────┘ └────┬─────┘ └────┬─────┘        │
        │       └────────────┴────────────┘              │
        │  nodo zona 1        nodo zona 2                │
        └───────────┬────────────────────┬───────────────┘
                    │ TLS 5432           │ logs/métricas
                    ▼                    ▼
        ┌────────────────────┐   ┌──────────────────────┐
        │ PostgreSQL Flexible│   │ Log Analytics        │
        │ privado (snet-db)  │   │ retención 90 días    │
        └─────────┬──────────┘   └──────────┬───────────┘
                  │ secreto                  │ consultas
                  ▼                          ▼
        ┌────────────────────┐   ┌──────────────────────┐
        │ Key Vault (RBAC)   │   │ 3 alertas + tablero  │
        └────────────────────┘   └──────────────────────┘

        ACR privado ◄── la kubelet identity descarga la imagen (AcrPull)
```

## 2. Recursos desplegados (nombres reales)

| Recurso | Nombre | Configuración |
|---|---|---|
| Grupo de recursos | `rg-coop-andina-prod` | `chilecentral` |
| VNet | `vnet-coop-andina-dtyo65` | `10.20.0.0/16` |
| Subred AKS | `snet-aks` | `10.20.1.0/24` |
| Subred BD | `snet-db` | `10.20.2.0/24`, delegada a PostgreSQL |
| NSG | `nsg-aks`, `nsg-db` | allow-list + deny por defecto |
| DNS privado | `private.postgres.database.azure.com` | vinculado a la VNet |
| ACR | `acrcoopandinadtyo65` | Basic, `admin_enabled=false` |
| Key Vault | `kv-coop-andina-dtyo65` | RBAC, purge protection 7 días |
| PostgreSQL | `pg-coop-andina-dtyo65` | `B_Standard_B1ms`, 32 GB, PG 16, sin IP pública |
| Log Analytics | `log-coop-andina-dtyo65` | 90 días, tope 1 GB/día |
| Grupo de acciones | `ag-coop-andina-dtyo65` | correo del equipo |
| Alertas | `alerta-errores-api`, `alerta-latencia-p95`, `alerta-disponibilidad-pods` | correo |
| Tablero | `dash-coop-andina` | 6 paneles |
| Política | `coop-andina-exigir-etiquetas` | deny sin 3 etiquetas |
| Presupuesto | `presupuesto-coop-andina` | USD 60, avisos 50/80/100 % |
| Estado Terraform | `stcoopandina449a19` / `tfstate` | fuera del repositorio |

## 3. Decisiones y por qué

### 3.1 Región única: `chilecentral`
La suscripción tiene la política `sys.regionrestriction`, que solo permite cinco
regiones. Se eligió `chilecentral` por cercanía al usuario y porque soporta
zonas de disponibilidad y AKS. Todo el diseño asume una sola región; la
resiliencia se logra con **zonas** (dentro de la región), no con réplicas
geográficas. Es una decisión forzada por la suscripción y está documentada.

### 3.2 Red propia (módulo `red`)
Se escribió un módulo propio porque el enunciado lo exige y porque permite
razonar el direccionamiento y las reglas de seguridad en un solo lugar.
- Azure CNI: cada pod recibe IP de `snet-aks`, por eso la subred es `/24` y
  `max_pods = 30`.
- `snet-db` está delegada a `Microsoft.DBforPostgreSQL/flexibleServers`: Azure
  inyecta el servidor en esa subred y no permite acceso público.
- DNS privado: el nombre `*.private.postgres.database.azure.com` solo resuelve
  dentro de la VNet.

### 3.3 Identidades y secretos
- AKS usa una identidad **UserAssigned** para el plano de control, con
  `Network Contributor` sobre la subred (sin ese permiso el clúster no se une a
  la VNet).
- La API usa **Workload Identity**: el `ServiceAccount banca/api` se federación
  con una UAMI y el CSI driver de Key Vault monta la contraseña como archivo.
  No hay contraseña en Git, en el `.tfvars`, en un `Secret` de Kubernetes ni en
  variables de entorno del pod.
- El usuario que ejecuta Terraform recibe `Key Vault Secrets Officer`; la
  identidad de la API solo `Key Vault Secrets User`. Es el mínimo privilegio
  posible para cada uno.

### 3.4 Base de datos
`B_Standard_B1ms` (Burstable) es la opción más barata que cumple: 1 vCPU,
2 GB de RAM, 32 GB de almacenamiento, PostgreSQL 16, backups de 7 días y
point-in-time restore. `require_secure_transport=on` obliga TLS.

`geo_redundant_backup_enabled = false`: Chile Central no ofrece backup
geo-redundante en esta suscripción. El RPO de 5 minutos se cumple con el
archivado continuo de WAL dentro de la región; el RTO se mide en la prueba de
recuperación.

### 3.5 Escalado y disponibilidad
- 3 réplicas mínimas: un pod puede caer sin afectar el servicio.
- `topologySpreadConstraints` entre zonas y nodos.
- HPA 3→8 al 60 % de CPU; 8 × 200m = 1,6 vCPU, debajo de los 4 vCPU de los dos
  nodos.
- PDB `minAvailable: 2`: un `drain` nunca deja menos de 2 pods.
- Rolling update `maxUnavailable: 0`, `maxSurge: 1` + `preStop` de 10 s.

### 3.6 Observabilidad y costo
- Log Analytics con retención de 90 días (auditoría) y tope diario de 1 GB
  (protección contra un pico de ingesta).
- El Registro de actividad de la suscripción se envía al mismo workspace.
- Presupuesto como código y etiquetas obligatorias por política: el costo y la
  propiedad de cada recurso son verificables.

## 4. Limitación encontrada: cuota de Entra ID

El tenant `udivirtual.com.bo` tiene agotada la cuota de objetos de Entra ID:

```
The directory object quota limit for the Tenant has been exceeded.
```

Crear una identidad administrada (o un AKS con identidad) devuelve ese error.
No es un problema de Terraform ni de la suscripción: es una cuota del directorio
compartido. Por eso el despliegue se dividió en dos fases:

1. **Fase desplegable (ejecutada):** red, ACR, Key Vault, PostgreSQL privado,
   Log Analytics, alertas, tablero, política, presupuesto y estado remoto.
2. **Fase AKS (bloqueada):** identidades, clúster, Workload Identity y
   federación. El código está completo y se activa con `habilitar_aks = true`
   cuando el administrador del tenant amplíe la cuota o libere objetos.

Esto se explica en detalle en [`documento-tecnico.md`](documento-tecnico.md).
