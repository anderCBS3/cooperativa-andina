terraform {
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = ">= 4.0.0, < 5.0.0"
    }
    time = {
      source  = "hashicorp/time"
      version = ">= 0.11.0"
    }
  }
}

variable "prefijo" {
  type = string
}

variable "resource_group_name" {
  type = string
}

variable "location" {
  type = string
}

variable "tenant_id" {
  type = string
}

variable "terraform_principal_id" {
  description = "Object ID del usuario/grupo que ejecuta Terraform (para que pueda escribir el secreto)"
  type        = string
}

variable "tags" {
  type    = map(string)
  default = {}
}

variable "log_analytics_workspace_id" {
  description = "Workspace para el diagnóstico del Key Vault (vacío = no crear)"
  type        = string
  default     = ""
}

variable "crear_identidad" {
  description = "Crear la identidad administrada de la API (requiere cupo de objetos en Entra ID)"
  type        = bool
  default     = true
}
