# Workload VNET
resource "azurerm_virtual_network" "workload" {
  name                = "vnet-${local.prefix}-workload"
  location            = azurerm_resource_group.demo.location
  resource_group_name = azurerm_resource_group.demo.name
  address_space       = ["10.40.0.0/16"]
}

resource "azurerm_subnet" "workload" {
  for_each = {
    akssystem        = "10.40.0.0/24"
    aksworkers       = "10.40.1.0/24"
    privateendpoints = "10.40.2.0/24"
    secondaryegress  = "10.40.3.0/24"
  }

  name                              = each.key
  resource_group_name               = azurerm_resource_group.demo.name
  virtual_network_name              = azurerm_virtual_network.workload.name
  address_prefixes                  = [each.value]
  private_endpoint_network_policies = each.key == "privateendpoints" ? "Disabled" : null
}

# Outbound VNET with Firewall
resource "azurerm_virtual_network" "outbound" {
  name                = "vnet-${local.prefix}-outbound"
  location            = azurerm_resource_group.demo.location
  resource_group_name = azurerm_resource_group.demo.name
  address_space       = ["10.50.0.0/16"]
}

resource "azurerm_subnet" "outbound" {
  for_each = {
    AzureFirewallSubnet = "10.50.0.0/26"
  }

  name                 = each.key
  resource_group_name  = azurerm_resource_group.demo.name
  virtual_network_name = azurerm_virtual_network.outbound.name
  address_prefixes     = [each.value]
}

resource "azurerm_virtual_network_peering" "workload_to_outbound" {
  name                      = "workload-to-outbound"
  resource_group_name       = azurerm_resource_group.demo.name
  virtual_network_name      = azurerm_virtual_network.workload.name
  remote_virtual_network_id = azurerm_virtual_network.outbound.id
  allow_forwarded_traffic   = true
}

resource "azurerm_virtual_network_peering" "outbound_to_workload" {
  name                      = "outbound-to-workload"
  resource_group_name       = azurerm_resource_group.demo.name
  virtual_network_name      = azurerm_virtual_network.outbound.name
  remote_virtual_network_id = azurerm_virtual_network.workload.id
  allow_forwarded_traffic   = true
}

resource "azurerm_route_table" "demo" {
  name                = "rt-${local.prefix}-workload"
  location            = azurerm_resource_group.demo.location
  resource_group_name = azurerm_resource_group.demo.name
}

resource "azurerm_route" "public_egress" {
  name                   = "PublicEgress"
  resource_group_name    = azurerm_resource_group.demo.name
  route_table_name       = azurerm_route_table.demo.name
  address_prefix         = "0.0.0.0/0"
  next_hop_type          = "VirtualAppliance"
  next_hop_in_ip_address = azurerm_firewall.egress.ip_configuration[0].private_ip_address
}

resource "azurerm_subnet_route_table_association" "demo" {
  for_each = toset(["akssystem", "aksworkers", "secondaryegress"])

  subnet_id      = azurerm_subnet.workload[each.key].id
  route_table_id = azurerm_route_table.demo.id

  depends_on = [
    azurerm_route.public_egress,
    azurerm_virtual_network_peering.workload_to_outbound,
    azurerm_virtual_network_peering.outbound_to_workload,
    azurerm_firewall_network_rule_collection.outbound,
  ]
}

# Primary NSG
resource "azurerm_network_security_group" "primary" {
  name                = "nsg-${local.prefix}-primary"
  location            = azurerm_resource_group.demo.location
  resource_group_name = azurerm_resource_group.demo.name
}

resource "azurerm_subnet_network_security_group_association" "primary" {
  subnet_id                 = azurerm_subnet.workload["aksworkers"].id
  network_security_group_id = azurerm_network_security_group.primary.id
}

# Secondary NSG
resource "azurerm_network_security_group" "secondary" {
  name                = "nsg-${local.prefix}-secondary"
  location            = azurerm_resource_group.demo.location
  resource_group_name = azurerm_resource_group.demo.name
}

# Allow HTTPS Egress only, deny all other outbound. 
resource "azurerm_network_security_rule" "secondary" {
  for_each = {
    AllowPublicHttps = {
      priority = 100, direction = "Outbound", access = "Allow"
      protocol = "Tcp", destination = "Internet", port = "443"
    }
    DenyPrivateEndpoint = {
      priority = 110, direction = "Outbound", access = "Deny"
      protocol = "*", destination = "10.40.2.0/24", port = "*"
    }
    DenyOtherOutbound = {
      priority = 200, direction = "Outbound", access = "Deny"
      protocol = "*", destination = "*", port = "*"
    }
  }

  name                        = each.key
  resource_group_name         = azurerm_resource_group.demo.name
  network_security_group_name = azurerm_network_security_group.secondary.name
  priority                    = each.value.priority
  direction                   = each.value.direction
  access                      = each.value.access
  protocol                    = each.value.protocol
  source_address_prefix       = "*"
  source_port_range           = "*"
  destination_address_prefix  = each.value.destination
  destination_port_range      = each.value.port
}

resource "azurerm_subnet_network_security_group_association" "secondary" {
  subnet_id                 = azurerm_subnet.workload["secondaryegress"].id
  network_security_group_id = azurerm_network_security_group.secondary.id
}
