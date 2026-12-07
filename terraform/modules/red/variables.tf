terraform {
  required_version = ">= 1.6.0"
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = ">= 4.0.0, < 5.0.0"
    }
  }
}

variable "prefijo" {
  description = "Prefijo de nombres de los recursos de red"
  type        = string
}

variable "resource_group_name" {
  type = string
}

variable "location" {
  type = string
}

variable "vnet_cidr" {
  description = "Espacio de direcciones de la VNet"
  type        = string
  default     = "10.20.0.0/16"
}

variable "aks_subnet_cidr" {
  description = "Subred del clúster AKS (los pods reciben IP de esta subred)"
  type        = string
  default     = "10.20.1.0/24"
}

variable "db_subnet_cidr" {
  description = "Subred delegada a PostgreSQL Flexible Server"
  type        = string
  default     = "10.20.2.0/24"
}

variable "puerto_api" {
  description = "Puerto de la API de banca expuesto por el balanceador"
  type        = number
  default     = 8080
}

variable "tags" {
  type    = map(string)
  default = {}
}
