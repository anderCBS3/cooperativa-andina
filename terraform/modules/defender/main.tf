terraform {
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = ">= 4.0.0, < 5.0.0"
    }
  }
}

# Contacto de seguridad: recibe las alertas de Defender for Cloud.
# El teléfono es obligatorio para el recurso; se usa un valor de marcador
# que debe reemplazarse por el real del equipo.
resource "azurerm_security_center_contact" "this" {
  name                = "default"
  email               = var.email
  phone               = var.phone
  alert_notifications = true
  alerts_to_admins    = true
}

# Defender for Key Vault: detecta accesos anómalos a secretos.
resource "azurerm_security_center_subscription_pricing" "key_vault" {
  tier          = "Standard"
  resource_type = "KeyVaults"

  # Azure devuelve subplan = "PerKeyVault" aunque no se configure; sin esto
  # Terraform intentaría reemplazar el recurso en cada plan.
  lifecycle {
    ignore_changes = [subplan]
  }
}

# Defender for Resource Manager: detecta operaciones sospechosas de gestión.
resource "azurerm_security_center_subscription_pricing" "arm" {
  tier          = "Standard"
  resource_type = "Arm"

  lifecycle {
    ignore_changes = [subplan]
  }
}

# Defender for Containers: escaneo de imágenes y protección de cargas.
# Sin nodos AKS el costo es mínimo; queda listo para cuando se cree el clúster.
resource "azurerm_security_center_subscription_pricing" "containers" {
  tier          = "Standard"
  resource_type = "Containers"

  lifecycle {
    ignore_changes = [subplan]
  }
}
