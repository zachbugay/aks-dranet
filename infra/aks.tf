resource "azurerm_kubernetes_cluster" "this" {
  name                      = "aks-${local.prefix}"
  location                  = azurerm_resource_group.demo.location
  resource_group_name       = azurerm_resource_group.demo.name
  node_resource_group       = "rg-${local.prefix}-dranet-nodes"
  dns_prefix                = "aks-${local.prefix}"
  kubernetes_version        = local.kubernetes_version
  oidc_issuer_enabled       = true
  workload_identity_enabled = true

  node_provisioning_profile {
    mode = "Manual"
  }

  default_node_pool {
    name           = "system"
    node_count     = 1
    vm_size        = "Standard_D4ads_v6"
    vnet_subnet_id = azurerm_subnet.workload["akssystem"].id
    max_pods       = 30
  }

  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.demo["control"].id]
  }

  kubelet_identity {
    client_id                 = azurerm_user_assigned_identity.demo["kubelet"].client_id
    object_id                 = azurerm_user_assigned_identity.demo["kubelet"].principal_id
    user_assigned_identity_id = azurerm_user_assigned_identity.demo["kubelet"].id
  }

  api_server_access_profile {
    authorized_ip_ranges = [
      "${trimspace(data.http.current_ip.response_body)}/32",
      "${azurerm_public_ip.firewall.ip_address}/32",
    ]
  }

  network_profile {
    network_plugin      = "azure"
    network_plugin_mode = "overlay"
    network_data_plane  = "cilium"
    network_policy      = "cilium"
    pod_cidr            = "10.244.0.0/16"
    service_cidr        = "10.60.0.0/16"
    dns_service_ip      = "10.60.0.10"
    outbound_type       = "userDefinedRouting"
    load_balancer_sku   = "standard"
  }

  depends_on = [
    azurerm_role_assignment.network,
    azurerm_role_assignment.kubelet_operator,
    azurerm_role_assignment.image_pull,
    azurerm_subnet_route_table_association.demo,
  ]

  lifecycle {
    ignore_changes = [default_node_pool[0].upgrade_settings, microsoft_defender]
  }
}

resource "azurerm_monitor_diagnostic_setting" "aks" {
  name                           = "diag-${local.prefix}-aks"
  target_resource_id             = azurerm_kubernetes_cluster.this.id
  log_analytics_workspace_id     = azurerm_log_analytics_workspace.demo.id
  log_analytics_destination_type = "Dedicated"

  enabled_log {
    category_group = "allLogs"
  }

  enabled_metric {
    category = "AllMetrics"
  }
}


# AzureRM does not yet expose the preview secondary-NIC configuration.
# https://techcommunity.microsoft.com/blog/azurenetworkingblog/multi-nic-support-on-aks-powered-by-dranet-%E2%80%93-now-in-public-preview/4563257
# Secondary interfaces are declared when you create the node pool.
# https://learn.microsoft.com/en-us/azure/templates/microsoft.containerservice/managedclusters/agentpools?pivots=deployment-language-arm-template
resource "azapi_resource" "multinic" {
  type      = "Microsoft.ContainerService/managedClusters/agentPools@2026-04-02-preview"
  name      = "multinic"
  parent_id = azurerm_kubernetes_cluster.this.id
  body = {
    properties = {
      count               = 1
      mode                = "User"
      vmSize              = "Standard_D4ads_v6"
      orchestratorVersion = local.kubernetes_version
      osType              = "Linux"
      osSKU               = "AzureLinux3"
      type                = "VirtualMachineScaleSets" # What type would be NAP?
      maxPods             = 30
      vnetSubnetID        = azurerm_subnet.workload["aksworkers"].id
      networkProfile = {
        secondaryNetworkInterfaces = [{
          type         = "Standard"
          vnetSubnetId = azurerm_subnet.workload["secondaryegress"].id
        }]
      }
    }
  }

  replace_triggers_refs = [
    "properties.vnetSubnetID",
    "properties.networkProfile.secondaryNetworkInterfaces",
  ]

  depends_on = [
    azurerm_subnet_route_table_association.demo,
    azurerm_subnet_network_security_group_association.secondary,
    azurerm_network_security_rule.secondary,
  ]
}
