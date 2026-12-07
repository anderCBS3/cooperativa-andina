terraform {
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = ">= 4.0.0, < 5.0.0"
    }
  }
}

variable "prefijo" {
  type = string
}

variable "resource_group_id" {
  type = string
}

variable "resource_group_name" {
  type = string
}

variable "subscription_id" {
  type = string
}

variable "email" {
  type = string
}

variable "monto_presupuesto_usd" {
  type    = number
  default = 60
}

variable "inicio_presupuesto" {
  description = "Primer día del mes en formato RFC3339 (ej. 2026-12-01T00:00:00Z)"
  type        = string
}

variable "tags" {
  type    = map(string)
  default = {}
}
