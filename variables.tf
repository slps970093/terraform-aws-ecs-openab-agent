# =============================================================================
# Root Module Variables
# =============================================================================

# -----------------------------------------------------------------------------
# Naming & Tagging
# -----------------------------------------------------------------------------

variable "namespace" {
  type        = string
  description = "Namespace (e.g. organization name)"
}

variable "stage" {
  type        = string
  description = "Stage (e.g. dev, staging, prod)"
}

variable "name" {
  type        = string
  default     = "openab"
  description = "Name for shared resources (cluster, bucket)"
}

variable "tags" {
  type        = map(string)
  default     = {}
  description = "Tags applied to all resources"
}

# -----------------------------------------------------------------------------
# AWS
# -----------------------------------------------------------------------------

variable "region" {
  type        = string
  default     = "us-east-1"
  description = "AWS region"
}

# -----------------------------------------------------------------------------
# Networking (existing VPC)
# -----------------------------------------------------------------------------

variable "vpc_id" {
  type        = string
  description = "Existing VPC ID"
}

variable "subnet_ids" {
  type        = list(string)
  description = "Subnet IDs for ECS tasks (public subnets recommended)"
}

variable "assign_public_ip" {
  type        = bool
  default     = true
  description = "Assign public IP to tasks (true for public subnets without NAT)"
}

# -----------------------------------------------------------------------------
# Bots Configuration (multi-bot, platform-agnostic)
# -----------------------------------------------------------------------------

variable "bots" {
  type = map(object({
    # Container image (override per bot if using platform-specific images)
    openab_image = optional(string, "ghcr.io/openabdev/openab:latest")

    # Task resources
    task_cpu    = optional(number, 512)
    task_memory = optional(number, 1024)

    # Environment variables — plain text, non-sensitive
    # Examples: OPENAB_AGENT_TYPE, OPENAB_MAX_SESSIONS, OPENAB_ALLOWED_CHANNELS
    environment = optional(map(string), {})

    # Secrets — stored in SSM Parameter Store as SecureString (free)
    # Key = env var name in container, Value = secret value
    # Examples: DISCORD_BOT_TOKEN, SLACK_BOT_TOKEN, ANTHROPIC_API_KEY, OPENAI_API_KEY
    secrets = optional(map(string), {})

    # OpenAB config.toml content (optional — env vars work without it)
    # Supports ${ENV_VAR} expansion, so you can reference secrets by name
    config_toml = optional(string, "")

    # Per-bot sidecar containers
    sidecar_containers = optional(list(object({
      name        = string
      image       = string
      cpu         = number
      memory      = number
      port        = number
      environment = map(string)
      command     = list(string)
      essential   = bool
    })), [])

    # Per-bot capacity provider override
    capacity_provider_strategy = optional(object({
      fargate_spot_weight = number
      fargate_spot_base   = number
      fargate_weight      = number
      fargate_base        = number
      }), {
      fargate_spot_weight = 100
      fargate_spot_base   = 0
      fargate_weight      = 1
      fargate_base        = 0
    })
  }))

  description = <<-EOT
    Map of bot instances to deploy. The key is the bot name.

    - environment: plain-text env vars (non-sensitive, visible in task def)
    - secrets: sensitive values stored in SSM Parameter Store SecureString (free, KMS encrypted)
              Injected into container at task launch via ECS secrets mechanism.
              Never visible in task definition or `terraform plan` output.
    
    Each bot gets its own ECS service, task def, IAM roles, SG, log group, and SSM parameters.
    All bots share the same ECS cluster and S3 bucket (path-isolated: s3://bucket/<bot-name>/data/).
  EOT
}
