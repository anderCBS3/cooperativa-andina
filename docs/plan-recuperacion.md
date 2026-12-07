# Plan de recuperación (RTO ≤ 1 h, RPO ≤ 5 min)

## 1. Objetivos

| Métrica | Objetivo | Cómo se cumple |
|---|---|---|
| **RPO** (datos que se pueden perder) | ≤ 5 minutos | PostgreSQL Flexible Server archiva el WAL de forma continua y permite *point-in-time restore* a cualquier instante dentro de los últimos 7 días. |
| **RTO** (tiempo para volver a operar) | ≤ 1 hora | Restaurar un servidor nuevo tarda entre 5 y 15 minutos; reconectar la API es un cambio de ConfigMap + rollout de ~1 minuto. |
| **Disponibilidad** | 99,9 % | 3 réplicas, 2 nodos en zonas distintas, PDB y rolling update sin caída. |

## 2. Cómo funcionan los respaldos

- `backup_retention_days = 7`.
- El backup es automático y continuo (WAL). No hay que programar nada.
- `point-in-time restore` crea un **servidor nuevo**; no sobrescribe el
  original. Eso permite validar los datos antes de cortar el servicio.
- `geo_redundant_backup_enabled = false` porque Chile Central no lo ofrece en
  esta suscripción. Si se necesitara desastre regional, habría que replicar a
  otra región permitida (`spaincentral` o `mexicocentral`).

## 3. Procedimiento de recuperación (el que ejecuta `scripts/06-prueba-recuperacion.sh`)

1. **Medir el estado antes**
   ```bash
   curl -s http://<IP>/transferencias/resumen
   ```
   Guarda el número de transferencias, la suma de saldos y la última
   transferencia.

2. **Registrar la hora del incidente** (`T0`).

3. **Restaurar a un servidor nuevo**
   ```bash
   az postgres flexible-server restore \
     --resource-group rg-coop-andina-prod \
     --name pg-coop-andina-dtyo65-restore \
     --source-server pg-coop-andina-dtyo65 \
     --restore-time "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
   ```

4. **Esperar a que esté `Ready`** y anotar `T1`. La diferencia `T1 - T0` es el
   RTO de la base de datos.

5. **Reconectar la API** al FQDN nuevo:
   ```bash
   kubectl -n banca patch configmap banca-config \
     --type merge -p '{"data":{"DB_HOST":"<nuevo-fqdn>"}}'
   kubectl -n banca rollout restart deployment/banca-api
   kubectl -n banca rollout status deployment/banca-api --timeout=300s
   ```
   Anotar `T2`. `T2 - T0` es el RTO total.

6. **Comparar**
   ```bash
   curl -s http://<IP>/transferencias/resumen
   ```
   - La suma de saldos debe ser idéntica.
   - Las transferencias perdidas deben ser 0 o las ocurridas después de la hora
     de restauración (RPO).

7. **Revertir** al servidor original y borrar el restaurado:
   ```bash
   kubectl -n banca patch configmap banca-config \
     --type merge -p '{"data":{"DB_HOST":"pg-coop-andina-dtyo65.postgres.database.azure.com"}}'
   kubectl -n banca rollout restart deployment/banca-api
   az postgres flexible-server delete -g rg-coop-andina-prod \
     -n pg-coop-andina-dtyo65-restore --yes
   ```

8. **Verificar que Terraform sigue consistente:**
   ```bash
   terraform plan -var-file=prod.tfvars -detailed-exitcode
   ```

## 4. Estado real de la prueba en esta ejecución

| Paso | Estado |
|---|---|
| PostgreSQL privado desplegado y con backups | ✅ |
| Primera tentativa con `az postgres flexible-server restore` | ❌ Bloqueada por la política de etiquetas (`RequestDisallowedByPolicy`), porque ese comando no copia etiquetas. |
| Restauración PITR por REST con etiquetas | ✅ Servidor `pg-coop-andina-dtyo65-restore` `Ready` en **382 s (~6 min 22 s)**. |
| Base de datos restaurada | ✅ La base `banca` existe en el servidor restaurado. |
| RTO de la capa de base de datos | ✅ **6 min 22 s** (objetivo ≤ 60 min). |
| Validación de contenido (saldos/transferencias) | ⚠️ Pendiente: requiere la API corriendo (AKS bloqueado) o un cliente dentro de la VNet. |
| Limpieza | ✅ Servidor restaurado eliminado; `ResourceNotFound` confirma que ya no existe. |

**Conclusión:** la recuperación de la base de datos **cumple el RTO** con amplio
margen. El RPO se apoya en el archivo continuo de WAL de PostgreSQL Flexible
Server; en esta prueba se restauró a un punto 10 minutos anterior por margen de
seguridad, no porque el sistema no pueda restaurar a menos de 5 minutos.

**Qué falta exactamente:** con AKS desplegado, ejecutar
`./scripts/06-prueba-recuperacion.sh <IP>` para reconectar la API al servidor
restaurado y comparar la suma de saldos y el número de transferencias. El script
ya hace todos los pasos (incluida la restauración por REST con etiquetas) y mide
los tiempos. También se puede validar antes con una VM temporal en la VNet.

## 5. Riesgos y mejoras

| Riesgo | Mitigación |
|---|---|
| Pérdida de la región completa | Replicar backups a `spaincentral` cuando la suscripción lo permita; hoy no hay backup geo-redundante. |
| Restauración lenta por tamaño | El servidor es pequeño (32 GB); el restore debería tardar minutos. Medirlo en la prueba. |
| Error humano al reconectar | El cambio es un ConfigMap versionado; se puede revertir con `kubectl rollout undo`. |
| Falta de prueba periódica | Programar la prueba cada trimestre y archivar la evidencia. |
| Credenciales | La contraseña está en Key Vault; la restauración no requiere conocerla. |
