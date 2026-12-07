terraform {
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = ">= 4.0.0, < 5.0.0"
    }
    random = {
      source  = "hashicorp/random"
      version = ">= 3.6.0"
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

variable "delegated_subnet_id" {
  type = string
}

variable "private_dns_zone_id" {
  type = string
}

variable "key_vault_id" {
  description = "Key Vault donde se guarda la contraseña de la base de datos"
  type        = string
}

variable "administrador" {
  type    = string
  default = "cooperativa"
}

variable "nombre_bd" {
  type    = string
  default = "banca"
}

variable "log_analytics_workspace_id" {
  description = "Workspace para el diagnóstico de PostgreSQL (vacío = no crear)"
  type        = string
  default     = ""
}

variable "tags" {
  type    = map(string)
  default = {}
}
