# =============================================================================
# Root Module — Shared Infrastructure + Multi-Bot Deployment
# =============================================================================

# -----------------------------------------------------------------------------
# Naming (shared)
# -----------------------------------------------------------------------------

module "label" {
  source  = "cloudposse/label/null"
  version = "~> 0.25"

  namespace = var.namespace
  stage     = var.stage
  name      = var.name
  tags      = var.tags
}

# -----------------------------------------------------------------------------
# ECS Cluster (shared by all bots)
# -----------------------------------------------------------------------------

resource "aws_ecs_cluster" "this" {
  name = module.label.id

  setting {
    name  = "containerInsights"
    value = "enabled"
  }

  tags = module.label.tags
}

resource "aws_ecs_cluster_capacity_providers" "this" {
  cluster_name = aws_ecs_cluster.this.name

  capacity_providers = ["FARGATE_SPOT", "FARGATE"]

  default_capacity_provider_strategy {
    capacity_provider = "FARGATE_SPOT"
    weight            = 100
  }

  default_capacity_provider_strategy {
    capacity_provider = "FARGATE"
    base              = 0
    weight            = 1
  }
}

# -----------------------------------------------------------------------------
# S3 Bucket (shared, per-bot path isolation)
# -----------------------------------------------------------------------------

resource "aws_s3_bucket" "state" {
  bucket        = "${module.label.id}-state"
  force_destroy = true
  tags          = module.label.tags
}

resource "aws_s3_bucket_versioning" "state" {
  bucket = aws_s3_bucket.state.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "state" {
  bucket = aws_s3_bucket.state.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "state" {
  bucket                  = aws_s3_bucket.state.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_lifecycle_configuration" "state" {
  bucket = aws_s3_bucket.state.id

  rule {
    id     = "state-lifecycle"
    status = "Enabled"
    filter {}

    transition {
      days          = 30
      storage_class = "STANDARD_IA"
    }

    noncurrent_version_expiration {
      noncurrent_days = 90
    }
  }
}

# -----------------------------------------------------------------------------
# Bot Instances (one per entry in var.bots)
# -----------------------------------------------------------------------------

module "bot" {
  source   = "./modules/bot"
  for_each = var.bots

  # Identity
  bot_name  = each.key
  namespace = var.namespace
  stage     = var.stage
  region    = var.region
  tags      = var.tags

  # Shared infra
  ecs_cluster_id   = aws_ecs_cluster.this.id
  vpc_id           = var.vpc_id
  subnet_ids       = var.subnet_ids
  assign_public_ip = var.assign_public_ip

  # Shared S3 bucket (path isolated per bot)
  s3_bucket_name = aws_s3_bucket.state.id
  s3_bucket_arn  = aws_s3_bucket.state.arn

  # Per-bot config
  openab_image = each.value.openab_image
  task_cpu     = each.value.task_cpu
  task_memory  = each.value.task_memory
  environment  = each.value.environment
  secrets      = each.value.secrets
  config_toml  = each.value.config_toml

  # Per-bot sidecars
  sidecar_containers = each.value.sidecar_containers

  # Per-bot capacity strategy
  capacity_provider_strategy = each.value.capacity_provider_strategy
}
