data "azurerm_client_config" "current" {}
data "azurerm_subscription" "current" {}

# Sufijo aleatorio para nombres globalmente únicos (ACR y Key Vault).
resource "random_string" "sufijo" {
  length  = 6
  special = false
  upper   = false
  numeric = true
}

locals {
  sufijo  = random_string.sufijo.result
  prefijo = "coop-andina-${local.sufijo}"

  tags = {
    centro_costo = var.centro_costo
    entorno      = var.entorno
    propietario  = var.propietario
  }
}

resource "azurerm_resource_group" "this" {
  name     = var.resource_group_name
  location = var.location
  tags     = local.tags
}

###############################################################################
# Red: módulo propio (VNet, subredes AKS/BD, NSG y DNS privado)
###############################################################################
module "red" {
  source = "../../modules/red"

  prefijo             = local.prefijo
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
  tags                = local.tags
}

###############################################################################
# Seguridad: Key Vault (RBAC) + identidad administrada de la API
###############################################################################
module "seguridad" {
  source = "../../modules/seguridad"

  prefijo                = local.prefijo
  resource_group_name    = azurerm_resource_group.this.name
  location               = azurerm_resource_group.this.location
  tenant_id              = data.azurerm_client_config.current.tenant_id
  terraform_principal_id = data.azurerm_client_config.current.object_id
  # La identidad de la API solo existe si se despliega AKS (Workload Identity).
  crear_identidad            = var.habilitar_aks
  log_analytics_workspace_id = module.observabilidad.workspace_id
  tags                       = local.tags
}

###############################################################################
# Registro de contenedores privado (sin usuario administrador)
###############################################################################
module "acr" {
  source = "../../modules/acr"

  nombre              = "acrcoopandina${local.sufijo}"
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
  tags                = local.tags
}

###############################################################################
# Observabilidad base: Log Analytics (90 días) + grupo de acciones por correo
###############################################################################
module "observabilidad" {
  source = "../../modules/observabilidad"

  prefijo             = local.prefijo
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
  email               = var.email_alertas
  subscription_id     = data.azurerm_subscription.current.subscription_id
  tags                = local.tags
}

###############################################################################
# PostgreSQL Flexible Server privado (subred delegada, sin acceso público)
###############################################################################
module "postgres" {
  source = "../../modules/postgres"

  prefijo                    = local.prefijo
  resource_group_name        = azurerm_resource_group.this.name
  location                   = azurerm_resource_group.this.location
  delegated_subnet_id        = module.red.db_subnet_id
  private_dns_zone_id        = module.red.private_dns_zone_id
  key_vault_id               = module.seguridad.key_vault_id
  log_analytics_workspace_id = module.observabilidad.workspace_id
  tags                       = local.tags

  depends_on = [module.seguridad]
}

###############################################################################
# AKS con 2 nodos en zonas distintas, identidad propia y Container Insights
###############################################################################
module "aks" {
  source = "../../modules/aks"
  count  = var.habilitar_aks ? 1 : 0

  prefijo                    = local.prefijo
  resource_group_name        = azurerm_resource_group.this.name
  location                   = azurerm_resource_group.this.location
  kubernetes_version         = var.kubernetes_version
  vm_size                    = var.vm_size
  node_count                 = var.node_count
  zones                      = var.zones
  subnet_id                  = module.red.aks_subnet_id
  acr_id                     = module.acr.id
  log_analytics_workspace_id = module.observabilidad.workspace_id
  tags                       = local.tags

  depends_on = [module.observabilidad, module.acr]
}

###############################################################################
# Federación Workload Identity: el ServiceAccount banca/api impersona la UAMI
###############################################################################
resource "azurerm_federated_identity_credential" "api" {
  count = var.habilitar_aks ? 1 : 0

  name                = "fc-banca-api"
  resource_group_name = azurerm_resource_group.this.name
  parent_id           = module.seguridad.uami_id
  audience            = ["api://AzureADTokenExchange"]
  issuer              = module.aks[0].oidc_issuer_url
  subject             = "system:serviceaccount:banca:api"
}

###############################################################################
# Alertas + tablero
###############################################################################
module "monitoreo" {
  source = "../../modules/monitoreo"

  prefijo             = local.prefijo
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
  log_analytics_id    = module.observabilidad.workspace_id
  action_group_id     = module.observabilidad.action_group_id
  tags                = local.tags
}

###############################################################################
# Gobernanza: política de etiquetas obligatorias + presupuesto con avisos
###############################################################################
module "gobernanza" {
  source = "../../modules/gobernanza"

  prefijo               = local.prefijo
  resource_group_id     = azurerm_resource_group.this.id
  resource_group_name   = azurerm_resource_group.this.name
  subscription_id       = data.azurerm_subscription.current.id
  email                 = var.email_alertas
  monto_presupuesto_usd = var.monto_presupuesto_usd
  inicio_presupuesto    = var.inicio_presupuesto
  tags                  = local.tags
}

###############################################################################
# Defender for Cloud: contacto de seguridad y 3 planes activos
###############################################################################
module "defender" {
  source = "../../modules/defender"

  email = var.email_alertas
  phone = var.telefono_alertas
}
