# Identidad del plano de control creada ANTES del clúster para poder darle
# permiso de red sobre la subred (si no, AKS no puede unirse a la VNet).
resource "azurerm_user_assigned_identity" "control_plane" {
  name                = "id-aks-${var.prefijo}"
  resource_group_name = var.resource_group_name
  location            = var.location
  tags                = var.tags
}

resource "azurerm_role_assignment" "red" {
  scope                = var.subnet_id
  role_definition_name = "Network Contributor"
  principal_id         = azurerm_user_assigned_identity.control_plane.principal_id
}

resource "azurerm_kubernetes_cluster" "this" {
  name                = "aks-${var.prefijo}"
  resource_group_name = var.resource_group_name
  location            = var.location
  dns_prefix          = "aks-${var.prefijo}"
  kubernetes_version  = var.kubernetes_version

  # Nivel gratuito: el plano de control no se cobra.
  sku_tier = "Free"

  # Workload Identity + proveedor de secretos de Key Vault (CSI driver).
  oidc_issuer_enabled       = true
  workload_identity_enabled = true

  key_vault_secrets_provider {
    secret_rotation_enabled = true
  }

  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.control_plane.id]
  }

  default_node_pool {
    name                 = "system"
    vm_size              = var.vm_size
    node_count           = var.node_count
    zones                = var.zones
    vnet_subnet_id       = var.subnet_id
    max_pods             = 30
    os_disk_size_gb      = 32
    type                 = "VirtualMachineScaleSets"
    auto_scaling_enabled = false
  }

  network_profile {
    network_plugin    = "azure"
    network_policy    = "azure"
    load_balancer_sku = "standard"
    outbound_type     = "loadBalancer"
    service_cidr      = "10.30.0.0/16"
    dns_service_ip    = "10.30.0.10"
  }

  oms_agent {
    log_analytics_workspace_id      = var.log_analytics_workspace_id
    msi_auth_for_monitoring_enabled = true
  }

  # Ventana de mantenimiento: los parches no caen en horario de atención.
  maintenance_window {
    allowed {
      day   = "Sunday"
      hours = [3, 4]
    }
  }

  tags = var.tags

  depends_on = [azurerm_role_assignment.red]
}

# El clúster descarga imágenes del ACR con su propia identidad (kubelet).
resource "azurerm_role_assignment" "acr_pull" {
  scope                = var.acr_id
  role_definition_name = "AcrPull"
  principal_id         = azurerm_kubernetes_cluster.this.kubelet_identity[0].object_id
}
