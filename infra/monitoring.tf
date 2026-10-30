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
