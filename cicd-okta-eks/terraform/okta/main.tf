terraform {
  required_providers {
    okta = {
      source  = "okta/okta"
      version = "~> 4.0"
    }
  }

  backend "s3" {
    bucket = "my-terraform-state"
    key    = "okta/terraform.tfstate"
    region = "us-east-1"
  }
}

provider "okta" {
  org_name  = var.okta_org_name
  base_url  = "okta.com"
  api_token = var.okta_api_token
}

variable "environment" {
  description = "Deployment environment (staging or production)"
  type        = string
}

variable "okta_org_name" {
  description = "Okta organisation name"
  type        = string
}

variable "okta_api_token" {
  description = "Okta API token"
  type        = string
  sensitive   = true
}

# ─ User Groups 
resource "okta_group" "engineers" {
  name        = "${var.environment}-engineers"
  description = "Engineering team — ${var.environment}"
}

resource "okta_group" "admins" {
  name        = "${var.environment}-admins"
  description = "Admin team — ${var.environment}"
}

# ── AWS SSO App (connects Okta to AWS via SAML) 
resource "okta_app_saml" "aws_sso" {
  label             = "AWS SSO (${var.environment})"
  sso_url           = "https://signin.aws.amazon.com/saml"
  recipient         = "https://signin.aws.amazon.com/saml"
  destination       = "https://signin.aws.amazon.com/saml"
  audience          = "https://signin.aws.amazon.com/saml"
  subject_name_id_template = "$${user.userName}"
  subject_name_id_format   = "urn:oasis:names:tc:SAML:1.1:nameid-format:emailAddress"
  response_signed          = true
  signature_algorithm      = "RSA_SHA256"
  digest_algorithm         = "SHA256"
  honor_force_authn        = false
  authn_context_class_ref  = "urn:oasis:names:tc:SAML:2.0:ac:classes:PasswordProtectedTransport"
}

resource "okta_app_group_assignments" "aws_sso_groups" {
  app_id = okta_app_saml.aws_sso.id

  group {
    id = okta_group.engineers.id
  }

  group {
    id = okta_group.admins.id
  }
}

# ─── MFA Policy 
resource "okta_policy_mfa" "default" {
  name        = "${var.environment}-mfa-policy"
  status      = "ACTIVE"
  description = "Require MFA for all users in ${var.environment}"

  groups_included = [
    okta_group.engineers.id,
    okta_group.admins.id,
  ]

  is_otp_enabled = true

}

# ─── Password Policy 
resource "okta_policy_password" "default" {
  name                      = "${var.environment}-password-policy"
  status                    = "ACTIVE"
  password_min_length       = 14
  password_min_lowercase    = 1
  password_min_uppercase    = 1
  password_min_number       = 1
  password_min_symbol       = 1
  password_exclude_username = true
  password_history_count    = 10
  password_max_age_days     = 90
  groups_included           = [okta_group.engineers.id, okta_group.admins.id]
}

output "aws_sso_metadata_url" {
  description = "Okta SAML metadata URL for AWS IAM Identity Center"
  value       = "https://${var.okta_org_name}.okta.com/app/${okta_app_saml.aws_sso.id}/sso/saml/metadata"
}
