locals {
  vnet_name = "vnet-${var.prefijo}"
}

resource "azurerm_virtual_network" "this" {
  name                = local.vnet_name
  resource_group_name = var.resource_group_name
  location            = var.location
  address_space       = [var.vnet_cidr]
  tags                = var.tags
}

# Subred del clúster: aquí viven los nodos y, con Azure CNI, también los pods.
resource "azurerm_subnet" "aks" {
  name                 = "snet-aks"
  resource_group_name  = var.resource_group_name
  virtual_network_name = azurerm_virtual_network.this.name
  address_prefixes     = [var.aks_subnet_cidr]
}

# Subred delegada exclusivamente a PostgreSQL Flexible Server (sin acceso público).
resource "azurerm_subnet" "db" {
  name                 = "snet-db"
  resource_group_name  = var.resource_group_name
  virtual_network_name = azurerm_virtual_network.this.name
  address_prefixes     = [var.db_subnet_cidr]

  # Azure agrega este service endpoint al delegar la subred a PostgreSQL
  # Flexible Server. Se declara para que `terraform plan` no muestre deriva.
  service_endpoints = ["Microsoft.Storage"]

  delegation {
    name = "postgresql-flexible"
    service_delegation {
      name = "Microsoft.DBforPostgreSQL/flexibleServers"
      actions = [
        "Microsoft.Network/virtualNetworks/subnets/join/action",
      ]
    }
  }
}

###############################################################################
# NSG del clúster AKS
# Solo se permite: la API desde Internet (el WAF iría delante en producción),
# las sondas del balanceador de Azure y el tráfico interno de la VNet.
###############################################################################
resource "azurerm_network_security_group" "aks" {
  name                = "nsg-aks"
  resource_group_name = var.resource_group_name
  location            = var.location
  tags                = var.tags

  security_rule {
    name                       = "permitir-api-publica"
    priority                   = 100
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = tostring(var.puerto_api)
    source_address_prefix      = "Internet"
    destination_address_prefix = "*"
    description                = "API de banca expuesta por el LoadBalancer de Azure (en producción queda detrás del WAF)"
  }

  security_rule {
    name                       = "permitir-sondas-balanceador"
    priority                   = 110
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "*"
    source_address_prefix      = "AzureLoadBalancer"
    destination_address_prefix = "*"
    description                = "Sondas de salud del balanceador de Azure"
  }

  security_rule {
    name                       = "permitir-trafico-interno-vnet"
    priority                   = 120
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "*"
    source_port_range          = "*"
    destination_port_range     = "*"
    source_address_prefix      = "VirtualNetwork"
    destination_address_prefix = "VirtualNetwork"
    description                = "Comunicación interna del clúster (API server, kubelet, DNS, pods)"
  }

  security_rule {
    name                       = "denegar-resto-entrante"
    priority                   = 4096
    direction                  = "Inbound"
    access                     = "Deny"
    protocol                   = "*"
    source_port_range          = "*"
    destination_port_range     = "*"
    source_address_prefix      = "*"
    destination_address_prefix = "*"
    description                = "Denegar por defecto cualquier otro tráfico entrante"
  }
}

resource "azurerm_subnet_network_security_group_association" "aks" {
  subnet_id                 = azurerm_subnet.aks.id
  network_security_group_id = azurerm_network_security_group.aks.id
}

###############################################################################
# NSG de la base de datos
# Solo la subred del clúster puede abrir conexiones al puerto 5432.
###############################################################################
resource "azurerm_network_security_group" "db" {
  name                = "nsg-db"
  resource_group_name = var.resource_group_name
  location            = var.location
  tags                = var.tags

  security_rule {
    name                       = "permitir-postgres-desde-aks"
    priority                   = 100
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "5432"
    source_address_prefix      = var.aks_subnet_cidr
    destination_address_prefix = var.db_subnet_cidr
    description                = "Solo los pods/nodos de la subred AKS pueden conectarse a PostgreSQL"
  }

  security_rule {
    name                       = "denegar-internet-entrante"
    priority                   = 4096
    direction                  = "Inbound"
    access                     = "Deny"
    protocol                   = "*"
    source_port_range          = "*"
    destination_port_range     = "*"
    source_address_prefix      = "Internet"
    destination_address_prefix = "*"
    description                = "La base de datos nunca acepta tráfico desde Internet"
  }
}

resource "azurerm_subnet_network_security_group_association" "db" {
  subnet_id                 = azurerm_subnet.db.id
  network_security_group_id = azurerm_network_security_group.db.id
}

###############################################################################
# DNS privado para PostgreSQL Flexible Server con integración a VNet.
# La API resuelve <servidor>.private.postgres.database.azure.com dentro de la VNet.
###############################################################################
resource "azurerm_private_dns_zone" "postgres" {
  name                = "private.postgres.database.azure.com"
  resource_group_name = var.resource_group_name
  tags                = var.tags
}

resource "azurerm_private_dns_zone_virtual_network_link" "postgres" {
  name                  = "link-postgres-${var.prefijo}"
  resource_group_name   = var.resource_group_name
  private_dns_zone_name = azurerm_private_dns_zone.postgres.name
  virtual_network_id    = azurerm_virtual_network.this.id
  registration_enabled  = false
}
