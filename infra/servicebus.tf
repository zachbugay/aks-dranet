resource "azurerm_servicebus_namespace" "demo" {
  name                          = "${local.prefix}-dranet"
  location                      = azurerm_resource_group.demo.location
  resource_group_name           = azurerm_resource_group.demo.name
  sku                           = "Premium"
  capacity                      = 1
  premium_messaging_partitions  = 1
  public_network_access_enabled = true
  local_auth_enabled            = false
  minimum_tls_version           = "1.2"

  network_rule_set {
    default_action                = "Deny"
    public_network_access_enabled = true
    ip_rules                      = ["${trimspace(data.http.current_ip.response_body)}/32"]
    trusted_services_allowed      = false
  }
}

resource "azurerm_servicebus_queue" "messages" {
  name         = "messages"
  namespace_id = azurerm_servicebus_namespace.demo.id
}

resource "azurerm_private_dns_zone" "servicebus" {
  name                = "privatelink.servicebus.windows.net"
  resource_group_name = azurerm_resource_group.demo.name
}

resource "azurerm_private_dns_zone_virtual_network_link" "workload" {
  name                 = "workload"
  private_dns_zone_id  = azurerm_private_dns_zone.servicebus.id
  virtual_network_id   = azurerm_virtual_network.workload.id
  registration_enabled = false
}

resource "azurerm_private_endpoint" "servicebus" {
  name                = "pe-${local.prefix}-servicebus"
  location            = azurerm_resource_group.demo.location
  resource_group_name = azurerm_resource_group.demo.name
  subnet_id           = azurerm_subnet.workload["privateendpoints"].id

  private_service_connection {
    name                           = "servicebus-${local.prefix}"
    private_connection_resource_id = azurerm_servicebus_namespace.demo.id
    subresource_names              = ["namespace"]
    is_manual_connection           = false
  }

  private_dns_zone_group {
    name                 = "servicebus"
    private_dns_zone_ids = [azurerm_private_dns_zone.servicebus.id]
  }
}
