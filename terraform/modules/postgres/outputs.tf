output "server_id" {
  value = azurerm_postgresql_flexible_server.this.id
}

output "fqdn" {
  value = azurerm_postgresql_flexible_server.this.fqdn
}

output "nombre" {
  value = azurerm_postgresql_flexible_server.this.name
}

output "nombre_bd" {
  value = var.nombre_bd
}

output "administrador" {
  value = var.administrador
}
