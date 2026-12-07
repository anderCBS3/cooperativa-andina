variable "location" {
  description = "Región permitida por la suscripción (política sys.regionrestriction)"
  type        = string
  default     = "chilecentral"
}

variable "resource_group_name" {
  type    = string
  default = "rg-coop-andina-prod"
}

variable "entorno" {
  type    = string
  default = "prod"
}

variable "centro_costo" {
  type    = string
  default = "AAS8501"
}

variable "propietario" {
  type    = string
  default = "Equipo Cooperativa Andina"
}

variable "telefono_alertas" {
  description = "Telefono de contacto de seguridad (marcador; reemplazar por el real)"
  type        = string
  default     = "+591-70000000"
}

variable "email_alertas" {
  type    = string
  default = "azuregenerico-30@udivirtual.com.bo"
}

variable "habilitar_aks" {
  description = "Desplegar AKS, Workload Identity y la identidad de la API. Se pone en false mientras el tenant de Entra ID no permita crear objetos."
  type        = bool
  default     = true
}

variable "kubernetes_version" {
  type    = string
  default = "1.36"
}

variable "vm_size" {
  type    = string
  default = "Standard_D2s_v3"
}

variable "node_count" {
  type    = number
  default = 2
}

variable "zones" {
  type    = list(string)
  default = ["1", "2"]
}

variable "monto_presupuesto_usd" {
  type    = number
  default = 60
}

variable "inicio_presupuesto" {
  type    = string
  default = "2026-12-01T00:00:00Z"
}
