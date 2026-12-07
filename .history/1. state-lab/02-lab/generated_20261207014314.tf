# __generated__ by Terraform
# Please review these resources and move them into your main configuration files.

# __generated__ by Terraform


variable "legacy_parameter_value" {
  type      = string
  sensitive = true
}

resource "aws_ssm_parameter" "legacy" {
  name  = "/state-lab/legacy"
  type  = "String"
  value = var.legacy_parameter_value
}