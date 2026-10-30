mock_provider "azurerm" {
  mock_data "azurerm_client_config" {
    defaults = {
      object_id = "00000000-0000-0000-0000-000000000001"
    }
  }

  mock_resource "azurerm_kubernetes_cluster" {
    defaults = {
      id              = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/demo/providers/Microsoft.ContainerService/managedClusters/demo"
      oidc_issuer_url = "https://issuer.example/"
      kube_config = [{
        host                   = "https://aks.example"
        client_certificate     = "bW9jaw=="
        client_key             = "bW9jaw=="
        cluster_ca_certificate = "bW9jaw=="
      }]
    }
  }

  mock_resource "azurerm_private_endpoint" {
    defaults = {
      private_service_connection = {
        private_ip_address = "10.40.2.4"
      }
    }
  }

  mock_resource "azurerm_container_registry" {
    defaults = {
      id           = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/demo/providers/Microsoft.ContainerRegistry/registries/demo"
      login_server = "demo.azurecr.io"
    }
  }

  mock_resource "azurerm_virtual_network" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/demo/providers/Microsoft.Network/virtualNetworks/workload"
    }
  }

  mock_resource "azurerm_subnet" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/demo/providers/Microsoft.Network/virtualNetworks/workload/subnets/demo"
    }
  }

  mock_resource "azurerm_nat_gateway" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/demo/providers/Microsoft.Network/natGateways/demo"
    }
  }

  mock_resource "azurerm_public_ip" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/demo/providers/Microsoft.Network/publicIPAddresses/demo"
    }
  }

  mock_resource "azurerm_network_security_group" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/demo/providers/Microsoft.Network/networkSecurityGroups/demo"
    }
  }

  mock_resource "azurerm_servicebus_namespace" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/demo/providers/Microsoft.ServiceBus/namespaces/demo"
    }
  }

  mock_resource "azurerm_private_dns_zone" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/demo/providers/Microsoft.Network/privateDnsZones/privatelink.servicebus.windows.net"
    }
  }

}

override_resource {
  target = azurerm_user_assigned_identity.demo["control"]
  values = {
    id           = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/demo/providers/Microsoft.ManagedIdentity/userAssignedIdentities/control"
    client_id    = "00000000-0000-0000-0000-000000000002"
    principal_id = "00000000-0000-0000-0000-000000000003"
  }
}

override_resource {
  target = azurerm_user_assigned_identity.demo["kubelet"]
  values = {
    id           = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/demo/providers/Microsoft.ManagedIdentity/userAssignedIdentities/kubelet"
    client_id    = "00000000-0000-0000-0000-000000000004"
    principal_id = "00000000-0000-0000-0000-000000000005"
  }
}

override_resource {
  target = azurerm_user_assigned_identity.demo["workload"]
  values = {
    id           = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/demo/providers/Microsoft.ManagedIdentity/userAssignedIdentities/workload"
    client_id    = "00000000-0000-0000-0000-000000000006"
    principal_id = "00000000-0000-0000-0000-000000000007"
  }
}

override_resource {
  target = azurerm_subnet.workload["aksworkers"]
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/demo/providers/Microsoft.Network/virtualNetworks/workload/subnets/aksworkers"
  }
}

override_resource {
  target = azurerm_subnet.workload["secondaryegress"]
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/demo/providers/Microsoft.Network/virtualNetworks/workload/subnets/secondaryegress"
  }
}

mock_provider "azapi" {}
mock_provider "kubectl" {}
mock_provider "local" {}
mock_provider "random" {}

mock_provider "http" {
  mock_data "http" {
    defaults = {
      response_body = "203.0.113.7\n"
    }
  }
}

run "demo_deployment" {
  command = apply

  assert {
    condition     = azurerm_kubernetes_cluster.demo.api_server_access_profile[0].authorized_ip_ranges == toset(["203.0.113.7/32"])
    error_message = "The API must authorize the detected public IP as a /32."
  }

  assert {
    condition = (
      azapi_resource.multinic.body.properties.vnetSubnetID == azurerm_subnet.workload["aksworkers"].id &&
      azapi_resource.multinic.body.properties.networkProfile.secondaryNetworkInterfaces[0].vnetSubnetId == azurerm_subnet.workload["secondaryegress"].id &&
      azurerm_subnet_nat_gateway_association.secondary.subnet_id == azurerm_subnet.workload["secondaryegress"].id &&
      azurerm_subnet_network_security_group_association.secondary.subnet_id == azurerm_subnet.workload["secondaryegress"].id
    )
    error_message = "The worker must use the workload subnets, with NAT and NSG on its secondary subnet."
  }

  assert {
    condition = (
      !azurerm_servicebus_namespace.demo.public_network_access_enabled &&
      !azurerm_servicebus_namespace.demo.local_auth_enabled &&
      !azurerm_servicebus_namespace.demo.network_rule_set[0].trusted_services_allowed &&
      azurerm_private_endpoint.servicebus.private_service_connection[0].private_connection_resource_id == azurerm_servicebus_namespace.demo.id &&
      azurerm_servicebus_queue.messages.namespace_id == azurerm_servicebus_namespace.demo.id
    )
    error_message = "Messaging must use the private-only, identity-authenticated Service Bus namespace."
  }

  assert {
    condition = (
      azurerm_kubernetes_cluster.demo.identity[0].identity_ids == toset([azurerm_user_assigned_identity.demo["control"].id]) &&
      azurerm_kubernetes_cluster.demo.kubelet_identity[0].user_assigned_identity_id == azurerm_user_assigned_identity.demo["kubelet"].id &&
      azurerm_role_assignment.servicebus.principal_id == azurerm_user_assigned_identity.demo["workload"].principal_id &&
      azurerm_role_assignment.servicebus.scope == azurerm_servicebus_namespace.demo.id &&
      azurerm_federated_identity_credential.workload.issuer == azurerm_kubernetes_cluster.demo.oidc_issuer_url &&
      yamldecode(kubectl_manifest.service_account.yaml_body).metadata.annotations["azure.workload.identity/client-id"] == azurerm_user_assigned_identity.demo["workload"].client_id
    )
    error_message = "The control-plane, kubelet, and federated workload identities must retain their separate roles."
  }

  assert {
    condition = (
      yamldecode(kubectl_manifest.network_policy.yaml_body).spec.egress[1].to[0].ipBlock.cidr == "${local.endpoint_ip}/32" &&
      !strcontains(yamldecode(kubectl_manifest.routing.yaml_body).data["configure-routing.sh"], "\r")
    )
    error_message = "The primary policy must use the discovered endpoint, and the Linux routing script must use LF."
  }
}
