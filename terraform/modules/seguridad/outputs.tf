output "key_vault_id" {
  value = azurerm_key_vault.this.id
}

output "key_vault_name" {
  value = azurerm_key_vault.this.name
}

output "uami_id" {
  value = try(azurerm_user_assigned_identity.api[0].id, null)
}

output "uami_client_id" {
  value = try(azurerm_user_assigned_identity.api[0].client_id, null)
}

output "uami_principal_id" {
  value = try(azurerm_user_assigned_identity.api[0].principal_id, null)
}

output "rbac_listo" {
  value     = time_sleep.esperar_rbac.id
  sensitive = false
}
