variable "region" {
  description = "AWS region for everything."
  type        = string
  default     = "us-east-2" # new-experience projects can only use the project's Region
}

variable "name" {
  description = "Prefix for resource names."
  type        = string
  default     = "cross-book"
}

variable "allowed_cidr" {
  description = "Who may reach the API on port 8080. CrossBook has no login, so keep this to your own IP (x.x.x.x/32)."
  type        = string
}

variable "alert_email" {
  description = "Where budget and CloudWatch alarm emails go. Keep it in terraform.tfvars, which is gitignored."
  type        = string
}

variable "monthly_budget_usd" {
  description = "AWS Budget limit; you get emails at 50%, 80% and 100% (forecast)."
  type        = number
  default     = 10
}

variable "image_tag" {
  description = "Image tag Terraform starts the service with. infra/deploy.sh deploys newer tags after that."
  type        = string
  default     = "latest"
}

variable "task_cpu" {
  description = "Fargate CPU units (256 = 0.25 vCPU)."
  type        = number
  default     = 256
}

variable "task_memory" {
  description = "Fargate memory in MiB. 1024 leaves the JVM headroom; 512 is the minimum for 0.25 vCPU."
  type        = number
  default     = 1024
}
