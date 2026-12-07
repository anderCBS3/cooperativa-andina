resource "azurerm_log_analytics_workspace" "this" {
  name                = "log-${var.prefijo}"
  resource_group_name = var.resource_group_name
  location            = var.location

  sku               = "PerGB2018"
  retention_in_days = 90 # requisito de auditoría: actividad y logs por 90 días

  # Control de gasto: tope diario de ingesta (FinOps).
  daily_quota_gb = 1

  tags = var.tags
}

resource "azurerm_monitor_action_group" "equipo" {
  name                = "ag-${var.prefijo}"
  resource_group_name = var.resource_group_name
  short_name          = "coopandina"

  email_receiver {
    name                    = "equipo-proyecto"
    email_address           = var.email
    use_common_alert_schema = true
  }

  tags = var.tags
}

# Registro de actividad de la suscripción (quién creó/cambió/borró recursos)
# enviado a Log Analytics, que lo conserva 90 días.
resource "azurerm_monitor_diagnostic_setting" "actividad" {
  name                       = "actividad-a-loganalytics"
  target_resource_id         = "/subscriptions/${var.subscription_id}"
  log_analytics_workspace_id = azurerm_log_analytics_workspace.this.id

  enabled_log {
    category = "Administrative"
  }

  enabled_log {
    category = "Policy"
  }

  enabled_log {
    category = "Security"
  }

  enabled_log {
    category = "ServiceHealth"
  }

  enabled_log {
    category = "ResourceHealth"
  }
}
