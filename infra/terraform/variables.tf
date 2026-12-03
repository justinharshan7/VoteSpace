variable "aws_account_id" {
  description = "Expected 12-digit AWS account ID. Prevents deploying to the wrong account."
  type        = string
  validation {
    condition     = can(regex("^[0-9]{12}$", var.aws_account_id))
    error_message = "Enter the 12-digit account ID from the successful Jenkins AWS connection test."
  }
}

variable "ssh_public_key_path" {
  description = "Public key derived from the Jenkins aws-ssh-key credential. Never the private key."
  type        = string
}

variable "ssh_allowed_cidr" {
  description = "Public IPv4 of the Jenkins agent's network, with /32."
  type        = string
  validation {
    condition     = can(cidrnetmask(var.ssh_allowed_cidr)) && endswith(var.ssh_allowed_cidr, "/32")
    error_message = "SSH access must be a single public IPv4 address followed by /32."
  }
}
