mock_provider "azurerm" {}
mock_provider "random" {}

mock_provider "http" {
  mock_data "http" {
    defaults = {
      response_body = "203.0.113.7"
    }
  }
}

run "overlay_with_cilium" {
  command = plan

  plan_options {
    target = [azurerm_kubernetes_cluster.demo]
  }

  assert {
    condition = (
      azurerm_kubernetes_cluster.demo.network_profile[0].network_plugin == "azure" &&
      azurerm_kubernetes_cluster.demo.network_profile[0].network_plugin_mode == "overlay" &&
      azurerm_kubernetes_cluster.demo.network_profile[0].network_data_plane == "cilium" &&
      azurerm_kubernetes_cluster.demo.network_profile[0].pod_cidr != null
    )
    error_message = "The cluster must use Azure CNI Overlay with Cilium and a separate pod address range."
  }
}
