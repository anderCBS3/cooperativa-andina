# Política propia: bloquea la creación de recursos sin las 3 etiquetas.
# mode = "Indexed" excluye los tipos de recurso que no soportan etiquetas
# (asignaciones de rol, vínculos de DNS, diagnósticos, etc.).
resource "azurerm_policy_definition" "etiquetas" {
  name         = "coop-andina-exigir-etiquetas"
  policy_type  = "Custom"
  mode         = "Indexed"
  display_name = "Exigir centro de costo, entorno y propietario"
  description  = "Impide crear recursos sin las etiquetas centro_costo, entorno y propietario."

  metadata = jsonencode({
    category = "Governance"
    version  = "1.0.0"
  })

  policy_rule = jsonencode({
    if = {
      not = {
        allOf = [
          { field = "tags['centro_costo']", exists = "true" },
          { field = "tags['entorno']", exists = "true" },
          { field = "tags['propietario']", exists = "true" },
        ]
      }
    }
    then = { effect = "deny" }
  })
}

resource "azurerm_resource_group_policy_assignment" "etiquetas" {
  name                 = "coop-andina-etiquetas"
  resource_group_id    = var.resource_group_id
  policy_definition_id = azurerm_policy_definition.etiquetas.id
  display_name         = "Etiquetas obligatorias en la plataforma"
  description          = "Bloquea recursos sin centro_costo, entorno y propietario."
  enforce              = true
}

# Presupuesto mensual con avisos al 50 %, 80 % y 100 %, definido como código.
resource "azurerm_consumption_budget_subscription" "this" {
  name            = "presupuesto-coop-andina"
  subscription_id = var.subscription_id
  amount          = var.monto_presupuesto_usd

  time_period {
    start_date = var.inicio_presupuesto
  }

  notification {
    enabled        = true
    operator       = "GreaterThan"
    threshold      = 50
    threshold_type = "Actual"
    contact_emails = [var.email]
  }

  notification {
    enabled        = true
    operator       = "GreaterThan"
    threshold      = 80
    threshold_type = "Actual"
    contact_emails = [var.email]
  }

  notification {
    enabled        = true
    operator       = "GreaterThan"
    threshold      = 100
    threshold_type = "Actual"
    contact_emails = [var.email]
  }
}
