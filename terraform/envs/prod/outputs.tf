output "resource_group_name" {
  value = azurerm_resource_group.this.name
}

output "location" {
  value = azurerm_resource_group.this.location
}

output "prefijo" {
  value = local.prefijo
}

output "acr_login_server" {
  value = module.acr.login_server
}

output "acr_name" {
  value = module.acr.name
}

output "aks_name" {
  value = try(module.aks[0].name, null)
}

output "aks_habilitado" {
  value = var.habilitar_aks
}

output "postgres_fqdn" {
  value = module.postgres.fqdn
}

output "postgres_db" {
  value = module.postgres.nombre_bd
}

output "postgres_user" {
  value = module.postgres.administrador
}

output "key_vault_name" {
  value = module.seguridad.key_vault_name
}

output "uami_client_id" {
  value = module.seguridad.uami_client_id
}

output "key_vault_id" {
  value = module.seguridad.key_vault_id
}

output "acr_id" {
  value = module.acr.id
}

output "tenant_id" {
  value = data.azurerm_client_config.current.tenant_id
}

output "log_analytics_id" {
  value = module.observabilidad.workspace_id
}

output "log_analytics_name" {
  value = module.observabilidad.workspace_name
}

output "dashboard_id" {
  value = module.monitoreo.dashboard_id
}

output "tags" {
  value = local.tags
}
