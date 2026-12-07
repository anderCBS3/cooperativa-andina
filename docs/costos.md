# Costos y FinOps

## 1. Precios de referencia (Chile Central, diciembre 2026)

| Componente | SKU | Precio unitario | Estimado 24/7 |
|---|---|---|---|
| PostgreSQL Flexible Server (cómputo) | `B_Standard_B1ms` | USD 0,0238/hora | ~USD 17,14/mes |
| PostgreSQL (almacenamiento) | 32 GB | ~USD 0,115/GB-mes | ~USD 3,68/mes |
| ACR | Basic | USD 0,1666/día | ~USD 5,00/mes |
| Log Analytics | PerGB2018 | ~USD 2,76/GB ingerido | variable (tope 1 GB/día) |
| IP pública | Standard, estática | USD 0,0036/hora | ~USD 2,63/mes |
| Load Balancer | Standard | ~USD 0,025/hora + datos | ~USD 18/mes |
| VM de nodo | `Standard_D2s_v3` | ~USD 0,096/hora (referencia) | ~USD 70/mes por nodo |
| Key Vault | Standard | ~USD 0,03 por 10 000 operaciones | < USD 1/mes |

> Los precios de VM en `chilecentral` no aparecen en la API pública de precios
> para esta suscripción; se usa el valor de referencia de la serie Dsv3. El
> presupuesto y el `destroy` diario protegen contra sorpresas.

## 2. Dos escenarios

### Fase 1 — lo que está desplegado hoy (sin AKS)

| Componente | USD/día | USD/mes |
|---|---|---|
| PostgreSQL B1ms + 32 GB | 0,69 | ~20,80 |
| ACR Basic | 0,17 | ~5,00 |
| Log Analytics (uso bajo) | 0,10 | ~3,00 |
| Defender for Cloud (KeyVaults/Arm/Containers) | ~0,00–0,17 | 0,00–5,00 |
| Key Vault / red / DNS | ~0,01 | < 1,00 |
| **Total** | **~0,97–1,14** | **~30,00–35,00** |

> Defender for Cloud incluye 30 días de prueba. Sin nodos AKS el plan de
> Containers casi no consume; Resource Manager y Key Vault se cobran por
> suscripción/operaciones. Consulta la tarifa vigente en tu suscripción.

Cabe holgadamente en el presupuesto de USD 60/mes.

### Fase 2 — plataforma completa con AKS

| Componente | USD/día | USD/mes |
|---|---|---|
| 2 × `Standard_D2s_v3` | 4,61 | ~138,00 |
| PostgreSQL + almacenamiento | 0,69 | ~20,80 |
| ACR Basic | 0,17 | ~5,00 |
| Load Balancer + IP pública | 0,69 | ~20,60 |
| Log Analytics (clúster pequeño) | 0,10–0,30 | 3,00–9,00 |
| **Total encendido 24/7** | **~6,30** | **~190,00** |

**Conclusión:** la plataforma completa no cabe en USD 60/mes si se deja
encendida todo el mes. El presupuesto de USD 60 es realista solo si se apaga
todos los días. Por eso la regla del proyecto es `terraform destroy` al final de
cada sesión.

## 3. Medidas de ahorro aplicadas

1. **Plano de control de AKS gratuito** (`sku_tier = "Free"`).
2. **PostgreSQL Burstable B1ms** y 32 GB (el mínimo práctico).
3. **ACR Basic** en lugar de Standard/Premium.
4. **Log Analytics con tope diario de 1 GB** y retención de 90 días (solo lo
   exigido por auditoría).
5. **Sin WAF, VPN ni réplicas geográficas** en el despliegue; solo diseño.
6. **Destruir al final de cada sesión**: los nodos y PostgreSQL son lo más caro.
7. **Estado remoto pequeño** (un Storage Account LRS).
8. **Registro temporal de construcción eliminado** (`rg-coop-andina-build`) en
   cuanto se importaron las imágenes al ACR definitivo.

## 4. Presupuesto como código

`terraform/modules/gobernanza` crea:

- Presupuesto mensual de **USD 60**.
- Avisos por correo al **50 %, 80 % y 100 %**.
- Etiquetas `centro_costo`, `entorno` y `propietario` en todos los recursos.
- Política que **deniega** recursos sin esas etiquetas (probada con un Storage
  Account real; ver `docs/evidencias/09-politica-etiquetas.log`).

Con eso, cualquier recurso nuevo queda atribuido a un centro de costo y el
gasto se puede vigilar desde Azure Cost Management.

## 5. Cómo estimar antes de desplegar

```bash
# Precio de la suscripción (Cost Management)
az consumption usage list --top 10 -o table

# Costo real por recurso (requiere permisos de lectura de costos)
az costmanagement query \
  --type ActualCost \
  --timeframe MonthToDate \
  --dataset-granularity Daily \
  --dataset-aggregation '{"totalCost":{"name":"Cost","function":"Sum"}}'
```

## 6. Riesgos de costo

| Riesgo | Control |
|---|---|
| Olvidar el clúster encendido | Presupuesto + aviso al 50 %; `destroy` al cerrar. |
| Pico de logs | Tope diario de 1 GB en Log Analytics. |
| Almacenamiento de ACR creciendo | Retención de imágenes; borrar tags viejos. |
| Backups geo-redundantes | Desactivados (no disponibles en la suscripción). |
| Recursos creados fuera de Terraform | Política de etiquetas + revisión semanal con `az resource list`. |
