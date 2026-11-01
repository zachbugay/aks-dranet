resource "azurerm_public_ip" "firewall" {
  name                = "pip-${local.prefix}-firewall"
  location            = azurerm_resource_group.demo.location
  resource_group_name = azurerm_resource_group.demo.name
  allocation_method   = "Static"
  sku                 = "Standard"

  lifecycle {
    ignore_changes = [ip_tags]
  }
}

resource "azurerm_firewall" "egress" {
  name                = "fw-${local.prefix}"
  location            = azurerm_resource_group.demo.location
  resource_group_name = azurerm_resource_group.demo.name
  sku_name            = "AZFW_VNet"
  sku_tier            = "Standard"

  ip_configuration {
    name                 = "egress"
    subnet_id            = azurerm_subnet.outbound["AzureFirewallSubnet"].id
    public_ip_address_id = azurerm_public_ip.firewall.id
  }
}

resource "azurerm_firewall_network_rule_collection" "outbound" {
  name                = "allow-outbound"
  azure_firewall_name = azurerm_firewall.egress.name
  resource_group_name = azurerm_resource_group.demo.name
  priority            = 100
  action              = "Allow"

  rule {
    name                  = "allow-all-outbound"
    source_addresses      = azurerm_virtual_network.workload.address_space
    destination_addresses = ["*"]
    destination_ports     = ["*"]
    protocols             = ["Any"]
  }
}

resource "azurerm_monitor_diagnostic_setting" "firewall" {
  name                           = "diag-${local.prefix}-firewall"
  target_resource_id             = azurerm_firewall.egress.id
  log_analytics_workspace_id     = azurerm_log_analytics_workspace.demo.id
  log_analytics_destination_type = "Dedicated"

  enabled_log {
    category_group = "allLogs"
  }

  enabled_metric {
    category = "AllMetrics"
  }
}
