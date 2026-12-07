output "policy_assignment_id" {
  value = azurerm_resource_group_policy_assignment.etiquetas.id
}

output "budget_id" {
  value = azurerm_consumption_budget_subscription.this.id
}
