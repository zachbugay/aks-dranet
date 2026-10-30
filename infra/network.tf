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

resource "azurerm_virtual_network" "outbound" {
  name                = "vnet-${local.prefix}-outbound"
  location            = azurerm_resource_group.demo.location
  resource_group_name = azurerm_resource_group.demo.name
  address_space       = ["10.50.0.0/16"]
}

resource "azurerm_subnet" "outbound" {
  for_each = {
    AzureFirewallSubnet = "10.50.0.0/26"
    outbound            = "10.50.1.0/24"
  }

  name                 = each.key
  resource_group_name  = azurerm_resource_group.demo.name
  virtual_network_name = azurerm_virtual_network.outbound.name
  address_prefixes     = [each.value]
}

resource "azurerm_public_ip" "egress" {
  name                = "pip-${local.prefix}-egress"
  location            = azurerm_resource_group.demo.location
  resource_group_name = azurerm_resource_group.demo.name
  allocation_method   = "Static"
  sku                 = "Standard"
  lifecycle {
    ignore_changes = [
      ip_tags
    ]
  }
}

resource "azurerm_nat_gateway" "egress" {
  name                = "nat-${local.prefix}"
  location            = azurerm_resource_group.demo.location
  resource_group_name = azurerm_resource_group.demo.name
  sku_name            = "Standard"
}

resource "azurerm_nat_gateway_public_ip_association" "egress" {
  nat_gateway_id       = azurerm_nat_gateway.egress.id
  public_ip_address_id = azurerm_public_ip.egress.id
}

resource "azurerm_subnet_nat_gateway_association" "secondary" {
  subnet_id      = azurerm_subnet.workload["secondaryegress"].id
  nat_gateway_id = azurerm_nat_gateway.egress.id
}

resource "azurerm_route_table" "demo" {
  for_each = toset(["aksworkers", "secondaryegress"])

  name                = "rt-${local.prefix}-${each.key}"
  location            = azurerm_resource_group.demo.location
  resource_group_name = azurerm_resource_group.demo.name
}

resource "azurerm_route" "demo" {
  for_each = {
    PrivateServiceBus = {
      subnet = "aksworkers", destination = "10.40.2.0/24", next_hop = "VnetLocal"
    }
    PublicEgress = {
      subnet = "secondaryegress", destination = "0.0.0.0/0", next_hop = "Internet"
    }
  }

  name                = each.key
  resource_group_name = azurerm_resource_group.demo.name
  route_table_name    = azurerm_route_table.demo[each.value.subnet].name
  address_prefix      = each.value.destination
  next_hop_type       = each.value.next_hop
}

resource "azurerm_subnet_route_table_association" "demo" {
  for_each = azurerm_route_table.demo

  subnet_id      = azurerm_subnet.workload[each.key].id
  route_table_id = each.value.id
}

resource "azurerm_network_security_group" "primary" {
  name                = "nsg-${local.prefix}-primary"
  location            = azurerm_resource_group.demo.location
  resource_group_name = azurerm_resource_group.demo.name
}

resource "azurerm_network_security_rule" "primary" {
  for_each = {
    AllowServiceBus = {
      priority = 100, access = "Allow", protocol = "Tcp", port = "5671"
    }
    DenyOtherPrivateEndpointTraffic = {
      priority = 110, access = "Deny", protocol = "*", port = "*"
    }
  }

  name                        = each.key
  resource_group_name         = azurerm_resource_group.demo.name
  network_security_group_name = azurerm_network_security_group.primary.name
  priority                    = each.value.priority
  direction                   = "Outbound"
  access                      = each.value.access
  protocol                    = each.value.protocol
  source_address_prefix       = "*"
  source_port_range           = "*"
  destination_address_prefix  = "10.40.2.0/24"
  destination_port_range      = each.value.port
}

resource "azurerm_subnet_network_security_group_association" "primary" {
  subnet_id                 = azurerm_subnet.workload["aksworkers"].id
  network_security_group_id = azurerm_network_security_group.primary.id
}

resource "azurerm_network_security_group" "secondary" {
  name                = "nsg-${local.prefix}-secondary"
  location            = azurerm_resource_group.demo.location
  resource_group_name = azurerm_resource_group.demo.name
}

resource "azurerm_network_security_rule" "secondary" {
  for_each = {
    AllowEntra = {
      priority = 100, direction = "Outbound", access = "Allow"
      protocol = "Tcp", destination = "AzureActiveDirectory", port = "443"
    }
    AllowAzureMonitor = {
      priority = 105, direction = "Outbound", access = "Allow"
      protocol = "Tcp", destination = "AzureMonitor", port = "443"
    }
    AllowPublicHttps = {
      priority = 106, direction = "Outbound", access = "Allow"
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
    DenyUnsolicitedInbound = {
      priority = 100, direction = "Inbound", access = "Deny"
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
