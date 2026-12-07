data "azurerm_client_config" "current" {}

# Identidad administrada asignada por el usuario que usa la API dentro de AKS
# (Workload Identity). El pod no guarda ninguna credencial.
#
# Es opcional: si el tenant de Entra ID no permite crear identidades (cuota de
# objetos agotada), se despliega todo lo demás y esta identidad se crea cuando
# la cuota esté disponible. Ver `crear_identidad` en variables.tf.
resource "azurerm_user_assigned_identity" "api" {
  count = var.crear_identidad ? 1 : 0

  name                = "id-api-${var.prefijo}"
  resource_group_name = var.resource_group_name
  location            = var.location
  tags                = var.tags
}

resource "azurerm_key_vault" "this" {
  name                = "kv-${var.prefijo}"
  resource_group_name = var.resource_group_name
  location            = var.location
  tenant_id           = var.tenant_id

  sku_name = "standard"

  # RBAC en el plano de datos (no access policies) y protección contra borrado.
  rbac_authorization_enabled = true
  purge_protection_enabled   = true
  soft_delete_retention_days = 7

  # El secreto se escribe/lee por la identidad administrada; no se expone la
  # contraseña en variables ni en el repositorio.
  public_network_access_enabled = true

  network_acls {
    default_action = "Allow"
    bypass         = "AzureServices"
  }

  tags = var.tags
}

# La identidad de la API puede leer secretos, nada más.
resource "azurerm_role_assignment" "api_lee_secretos" {
  count = var.crear_identidad ? 1 : 0

  scope                = azurerm_key_vault.this.id
  role_definition_name = "Key Vault Secrets User"
  principal_id         = azurerm_user_assigned_identity.api[0].principal_id
}

# El usuario que ejecuta Terraform necesita escribir el secreto de la BD.
resource "azurerm_role_assignment" "terraform_escribe_secretos" {
  scope                = azurerm_key_vault.this.id
  role_definition_name = "Key Vault Secrets Officer"
  principal_id         = var.terraform_principal_id
}

# La asignación de RBAC tarda en propagarse al plano de datos; esperamos antes
# de que PostgreSQL intente guardar su contraseña en Key Vault.
resource "time_sleep" "esperar_rbac" {
  depends_on = [
    azurerm_role_assignment.terraform_escribe_secretos,
  ]
  create_duration = "60s"
}

# Diagnóstico del Key Vault al workspace de 90 días. Es una de las
# recomendaciones de Defender for Cloud (registro de auditoría del almacén).
resource "azurerm_monitor_diagnostic_setting" "key_vault" {
  count = var.log_analytics_workspace_id == "" ? 0 : 1

  name                       = "kv-a-loganalytics"
  target_resource_id         = azurerm_key_vault.this.id
  log_analytics_workspace_id = var.log_analytics_workspace_id

  enabled_log {
    category = "AuditEvent"
  }

  enabled_metric {
    category = "AllMetrics"
  }
}
