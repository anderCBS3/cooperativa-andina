# Contraseña generada por Terraform. Nunca se escribe en un .tfvars ni en el
# repositorio: se guarda directamente en Key Vault.
resource "random_password" "db" {
  length      = 28
  special     = false
  min_upper   = 2
  min_lower   = 2
  min_numeric = 2
}

resource "azurerm_postgresql_flexible_server" "this" {
  name                = "pg-${var.prefijo}"
  resource_group_name = var.resource_group_name
  location            = var.location
  version             = "16"

  # Burstable es la opción más económica para el proyecto (FinOps).
  sku_name   = "B_Standard_B1ms"
  storage_mb = 32768

  administrator_login    = var.administrador
  administrator_password = random_password.db.result

  backup_retention_days        = 7
  geo_redundant_backup_enabled = false # no disponible en Azure for Students / Chile Central

  # Sin acceso público: solo se llega desde la subred delegada de la VNet.
  public_network_access_enabled = false
  delegated_subnet_id           = var.delegated_subnet_id
  private_dns_zone_id           = var.private_dns_zone_id

  zone = "1"

  tags = var.tags

  lifecycle {
    ignore_changes = [zone]
  }
}

# Obliga cifrado TLS en todas las conexiones (la API usa sslmode=require).
resource "azurerm_postgresql_flexible_server_configuration" "tls" {
  name      = "require_secure_transport"
  server_id = azurerm_postgresql_flexible_server.this.id
  value     = "on"
}

resource "azurerm_postgresql_flexible_server_database" "banca" {
  name      = var.nombre_bd
  server_id = azurerm_postgresql_flexible_server.this.id
  charset   = "UTF8"
  collation = "en_US.utf8"
}

###############################################################################
# Secreto: la contraseña se guarda en Key Vault. La API la monta como archivo
# mediante el CSI driver de Key Vault + Workload Identity.
###############################################################################
resource "azurerm_key_vault_secret" "db_password" {
  name         = "db-password"
  value        = random_password.db.result
  key_vault_id = var.key_vault_id
  content_type = "text/plain"

  tags = var.tags
}

# Diagnóstico de PostgreSQL al workspace de 90 días. Otra recomendación de
# Defender for Cloud: sin esto, no hay logs de conexión ni de errores.
resource "azurerm_monitor_diagnostic_setting" "postgres" {
  count = var.log_analytics_workspace_id == "" ? 0 : 1

  name                       = "pg-a-loganalytics"
  target_resource_id         = azurerm_postgresql_flexible_server.this.id
  log_analytics_workspace_id = var.log_analytics_workspace_id

  enabled_log {
    category = "PostgreSQLLogs"
  }

  enabled_metric {
    category = "AllMetrics"
  }
}
