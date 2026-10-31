output "resource_group_name" {
  value = azurerm_resource_group.demo.name
}

output "cluster_name" {
  value = azurerm_kubernetes_cluster.this.name
}

output "servicebus_namespace" {
  value = "${azurerm_servicebus_namespace.demo.name}.servicebus.windows.net"
}

output "application_insights_name" {
  value = azurerm_application_insights.demo.name
}

output "applicationinsights_connection_string" {
  value     = azurerm_application_insights.demo.connection_string
  sensitive = true
}
