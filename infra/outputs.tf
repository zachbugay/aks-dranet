output "ACR_LOGIN_SERVER" {
  value = azurerm_container_registry.demo.login_server
}

output "ACR_NAME" {
  value = azurerm_container_registry.demo.name
}

output "AKS_CLUSTER_NAME" {
  value = azurerm_kubernetes_cluster.this.name
}

output "AKS_DNS_IP" {
  value = azurerm_kubernetes_cluster.this.network_profile[0].dns_service_ip
}

output "AKS_RESOURCE_GROUP" {
  value = azurerm_resource_group.demo.name
}

output "APPLICATIONINSIGHTS_NAME" {
  value = azurerm_application_insights.demo.name
}

output "APPLICATIONINSIGHTS_CONNECTION_STRING" {
  value     = azurerm_application_insights.demo.connection_string
  sensitive = true
}

output "DEPLOYMENT_TOKEN" {
  value = local.prefix
}

output "SERVICEBUS_NAMESPACE" {
  value = "${azurerm_servicebus_namespace.demo.name}.servicebus.windows.net"
}

output "SERVICEBUS_PRIVATE_ENDPOINT_IP" {
  value = azurerm_private_endpoint.servicebus.private_service_connection[0].private_ip_address
}

output "WORKLOAD_CLIENT_ID" {
  value = azurerm_user_assigned_identity.demo["workload"].client_id
}
