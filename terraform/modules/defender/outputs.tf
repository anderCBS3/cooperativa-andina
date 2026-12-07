output "contacto_id" {
  value = azurerm_security_center_contact.this.id
}

output "planes" {
  value = {
    key_vault  = azurerm_security_center_subscription_pricing.key_vault.tier
    arm        = azurerm_security_center_subscription_pricing.arm.tier
    containers = azurerm_security_center_subscription_pricing.containers.tier
  }
}
