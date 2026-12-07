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

variable "resource_group_name" {
  type = string
}

variable "location" {
  type = string
}

variable "log_analytics_id" {
  type = string
}

variable "action_group_id" {
  type = string
}

variable "tags" {
  type    = map(string)
  default = {}
}
