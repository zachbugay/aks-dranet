resource "azurerm_log_analytics_workspace" "demo" {
  name                           = "log-${local.prefix}"
  location                       = azurerm_resource_group.demo.location
  resource_group_name            = azurerm_resource_group.demo.name
  sku                            = "PerGB2018"
  retention_in_days              = 30
  internet_ingestion_access_type = "Enabled"
  internet_query_access_type     = "Enabled"
}

resource "azurerm_application_insights" "demo" {
  name                       = "appi-${local.prefix}"
  location                   = azurerm_resource_group.demo.location
  resource_group_name        = azurerm_resource_group.demo.name
  workspace_id               = azurerm_log_analytics_workspace.demo.id
  application_type           = "other"
  retention_in_days          = 30
  internet_ingestion_enabled = true
  internet_query_enabled     = true
}

resource "azurerm_monitor_diagnostic_setting" "servicebus" {
  name                           = "diag-${local.prefix}-servicebus"
  target_resource_id             = azurerm_servicebus_namespace.demo.id
  log_analytics_workspace_id     = azurerm_log_analytics_workspace.demo.id
  log_analytics_destination_type = "Dedicated"

  enabled_log {
    category_group = "allLogs"
  }

  enabled_metric {
    category = "AllMetrics"
  }
}
# TODO: This isn't deleting properly.
# resource "azurerm_network_watcher" "regional" {
#   name                = "nw-${local.prefix}-${azurerm_resource_group.demo.location}"
#   location            = azurerm_resource_group.demo.location
#   resource_group_name = "rg-dragmzr-dranet"
# }

# resource "azurerm_storage_account" "flow_logs" {
#   name                            = "${local.prefix}flowlogs"
#   resource_group_name             = azurerm_resource_group.demo.name
#   location                        = azurerm_resource_group.demo.location
#   account_kind                    = "StorageV2"
#   account_tier                    = "Standard"
#   account_replication_type        = "LRS"
#   min_tls_version                 = "TLS1_2"
#   allow_nested_items_to_be_public = false

#   tags = {
#     SecurityControl = "Ignore"
#   }

#   blob_properties {
#     versioning_enabled = false
#   }
# }

# resource "azurerm_network_watcher_flow_log" "vnet" {
#   for_each = {
#     workload = azurerm_virtual_network.workload.id
#     outbound = azurerm_virtual_network.outbound.id
#   }

#   name                 = "fl-${local.prefix}-${each.key}"
#   network_watcher_name = azurerm_network_watcher.regional.name
#   resource_group_name  = azurerm_network_watcher.regional.resource_group_name
#   location             = azurerm_resource_group.demo.location
#   target_resource_id   = each.value
#   storage_account_id   = azurerm_storage_account.flow_logs.id
#   enabled              = true
#   version              = 2

#   retention_policy {
#     enabled = true
#     days    = 1
#   }

#   traffic_analytics {
#     enabled               = true
#     workspace_id          = azurerm_log_analytics_workspace.demo.workspace_id
#     workspace_region      = azurerm_log_analytics_workspace.demo.location
#     workspace_resource_id = azurerm_log_analytics_workspace.demo.id
#     interval_in_minutes   = 10
#   }
# }
