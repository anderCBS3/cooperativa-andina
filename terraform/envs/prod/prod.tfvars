location              = "chilecentral"
resource_group_name   = "rg-coop-andina-prod"
entorno               = "prod"
centro_costo          = "AAS8501"
propietario           = "Equipo Cooperativa Andina"
email_alertas         = "azuregenerico-30@udivirtual.com.bo"
kubernetes_version    = "1.36"
vm_size               = "Standard_D2s_v3"
node_count            = 2
zones                 = ["1", "2"]
monto_presupuesto_usd = 60
inicio_presupuesto    = "2026-12-01T00:00:00Z"

# El tenant de Entra ID no permite crear identidades administradas (cuota
# agotada), asi que AKS queda desactivado. Poner en true cuando se amplie
# la cuota: un solo `terraform apply` crea el cluster y la identidad.
habilitar_aks = false
