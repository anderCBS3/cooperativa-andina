output "vnet_id" {
  value = azurerm_virtual_network.this.id
}

output "vnet_name" {
  value = azurerm_virtual_network.this.name
}

output "aks_subnet_id" {
  value = azurerm_subnet.aks.id
}

output "db_subnet_id" {
  value = azurerm_subnet.db.id
}

output "db_subnet_cidr" {
  value = var.db_subnet_cidr
}

output "private_dns_zone_id" {
  value = azurerm_private_dns_zone.postgres.id
}
