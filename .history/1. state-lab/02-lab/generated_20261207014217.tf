# __generated__ by Terraform
# Please review these resources and move them into your main configuration files.

# __generated__ by Terraform
resource "aws_ssm_parameter" "legacy" {
  allowed_pattern  = ""
  arn              = "arn:aws:ssm:us-east-1:724772059772:parameter/state-lab/legacy"
  data_type        = "text"
  description      = ""
  has_value_wo     = false
  id               = "/state-lab/legacy"
  key_id           = ""
  name             = "/state-lab/legacy"
  overwrite        = null
  region           = "us-east-1"
  tags             = {}
  tags_all         = {}
  tier             = "Standard"
  type             = "String"
  value            = null # sensitive
  value_wo         = null # sensitive
  value_wo_version = null
  version          = 1
}

variable "legacy_parameter_value" {
  type      = string
  sensitive = true
}

resource "aws_ssm_parameter" "legacy" {
  name  = "/state-lab/legacy"
  type  = "String"
  value = var.legacy_parameter_value
}