resource "azurerm_container_registry" "this" {
  name                = var.nombre
  resource_group_name = var.resource_group_name
  location            = var.location

  # El nivel Basic alcanza para el proyecto; sin usuario administrador:
  # el clúster se autentica con su identidad administrada (AcrPull).
  sku           = "Basic"
  admin_enabled = false

  public_network_access_enabled = true
  network_rule_bypass_option    = "AzureServices"

  tags = var.tags
}

output "id" {
  value = azurerm_container_registry.this.id
}

output "login_server" {
  value = azurerm_container_registry.this.login_server
}

output "name" {
  value = azurerm_container_registry.this.name
}
