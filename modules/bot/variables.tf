# =============================================================================
# modules/bot — Input Variables
# =============================================================================

variable "bot_name" {
  type        = string
  description = "Unique name for this bot instance"
}

variable "namespace" {
  type        = string
  description = "Namespace for naming"
}

variable "stage" {
  type        = string
  description = "Stage (dev/staging/prod)"
}

variable "region" {
  type        = string
  description = "AWS region"
}

variable "tags" {
  type        = map(string)
  default     = {}
  description = "Tags to apply to all resources"
}

# -----------------------------------------------------------------------------
# Cluster & Networking (passed from root)
# -----------------------------------------------------------------------------

variable "ecs_cluster_id" {
  type        = string
  description = "ECS cluster ID to deploy this bot into"
}

variable "vpc_id" {
  type        = string
  description = "VPC ID for the security group"
}

variable "subnet_ids" {
  type        = list(string)
  description = "Subnet IDs for the ECS service"
}

variable "assign_public_ip" {
  type        = bool
  default     = true
  description = "Assign public IP to the task"
}

# -----------------------------------------------------------------------------
# S3 State (shared bucket, per-bot path)
# -----------------------------------------------------------------------------

variable "s3_bucket_name" {
  type        = string
  description = "Shared S3 bucket name for state backup"
}

variable "s3_bucket_arn" {
  type        = string
  description = "Shared S3 bucket ARN for IAM policy"
}

# -----------------------------------------------------------------------------
# Container
# -----------------------------------------------------------------------------

variable "openab_image" {
  type        = string
  default     = "ghcr.io/openabdev/openab:latest"
  description = "Container image for OpenAB"
}

variable "task_cpu" {
  type        = number
  default     = 512
  description = "CPU units for the task (512 = 0.5 vCPU)"
}

variable "task_memory" {
  type        = number
  default     = 1024
  description = "Memory in MiB for the task (1024 = 1 GB)"
}

# -----------------------------------------------------------------------------
# Environment Variables (plain text — non-sensitive)
# -----------------------------------------------------------------------------

variable "environment" {
  type        = map(string)
  default     = {}
  description = <<-EOT
    Non-sensitive environment variables for the main container.
    Examples: OPENAB_AGENT_TYPE, OPENAB_MAX_SESSIONS, OPENAB_ALLOWED_CHANNELS, etc.
  EOT
}

# -----------------------------------------------------------------------------
# Secrets (stored in SSM Parameter Store as SecureString)
# -----------------------------------------------------------------------------

variable "secrets" {
  type        = map(string)
  default     = {}
  description = <<-EOT
    Sensitive environment variables stored in SSM Parameter Store (SecureString).
    Key = env var name in container, Value = the secret value.
    Examples: DISCORD_BOT_TOKEN, SLACK_BOT_TOKEN, ANTHROPIC_API_KEY, OPENAI_API_KEY, etc.
    These are created as SSM parameters and injected via ECS secrets at task launch.
    Values are encrypted at rest by KMS via SSM SecureString.
  EOT
}

# -----------------------------------------------------------------------------
# OpenAB Config (config.toml content)
# -----------------------------------------------------------------------------

variable "config_toml" {
  type        = string
  default     = ""
  description = "Content of config.toml for this bot. If empty, OpenAB uses env vars. Supports dollar-brace env var expansion at runtime."
}

# -----------------------------------------------------------------------------
# Sidecar Containers
# -----------------------------------------------------------------------------

variable "sidecar_containers" {
  type = list(object({
    name        = string
    image       = string
    cpu         = number
    memory      = number
    port        = number
    environment = map(string)
    command     = list(string)
    essential   = bool
  }))
  default     = []
  description = "Sidecar containers to run alongside OpenAB"
}

# -----------------------------------------------------------------------------
# Capacity Provider Strategy
# -----------------------------------------------------------------------------

variable "capacity_provider_strategy" {
  type = object({
    fargate_spot_weight = number
    fargate_spot_base   = number
    fargate_weight      = number
    fargate_base        = number
  })
  default = {
    fargate_spot_weight = 100
    fargate_spot_base   = 0
    fargate_weight      = 1
    fargate_base        = 0
  }
  description = "Capacity provider strategy"
}
