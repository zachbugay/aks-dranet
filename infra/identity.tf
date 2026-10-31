resource "azurerm_user_assigned_identity" "demo" {
  for_each = toset(["control", "kubelet", "workload"])

  name                = "id-${local.prefix}-${each.key}"
  location            = azurerm_resource_group.demo.location
  resource_group_name = azurerm_resource_group.demo.name
}

resource "azurerm_container_registry" "demo" {
  name                 = "${local.prefix}dranetacr"
  location             = azurerm_resource_group.demo.location
  resource_group_name  = azurerm_resource_group.demo.name
  sku                  = "Basic"
  admin_enabled        = false
  role_assignment_mode = "LegacyRegistryPermissions"
}

resource "azurerm_role_assignment" "network" {
  scope                            = azurerm_virtual_network.workload.id
  role_definition_name             = "Network Contributor"
  principal_id                     = azurerm_user_assigned_identity.demo["control"].principal_id
  principal_type                   = "ServicePrincipal"
  skip_service_principal_aad_check = true
}

resource "azurerm_role_assignment" "kubelet_operator" {
  scope                            = azurerm_user_assigned_identity.demo["kubelet"].id
  role_definition_name             = "Managed Identity Operator"
  principal_id                     = azurerm_user_assigned_identity.demo["control"].principal_id
  principal_type                   = "ServicePrincipal"
  skip_service_principal_aad_check = true
}

resource "azurerm_role_assignment" "image_pull" {
  scope                            = azurerm_container_registry.demo.id
  role_definition_name             = "AcrPull"
  principal_id                     = azurerm_user_assigned_identity.demo["kubelet"].principal_id
  principal_type                   = "ServicePrincipal"
  skip_service_principal_aad_check = true
}

resource "azurerm_role_assignment" "servicebus" {
  scope                            = azurerm_servicebus_namespace.demo.id
  role_definition_name             = "Azure Service Bus Data Owner"
  principal_id                     = azurerm_user_assigned_identity.demo["workload"].principal_id
  principal_type                   = "ServicePrincipal"
  skip_service_principal_aad_check = true
}

resource "azurerm_federated_identity_credential" "workload" {
  name                      = "dranet-demo"
  user_assigned_identity_id = azurerm_user_assigned_identity.demo["workload"].id
  audience                  = ["api://AzureADTokenExchange"]
  issuer                    = azurerm_kubernetes_cluster.this.oidc_issuer_url
  subject                   = "system:serviceaccount:dranet-demo:dranet-demo"
}
