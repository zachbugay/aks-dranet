variable "environment" {
  description = "Environment name, such as dev, qa, prod."
  type        = string
}

variable "location" {
  description = "Azure region to deploy resources."
  type        = string
}
