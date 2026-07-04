# =============================================================================
# modules/bot — Main Resources
# =============================================================================

# -----------------------------------------------------------------------------
# Naming
# -----------------------------------------------------------------------------

module "label" {
  source  = "cloudposse/label/null"
  version = "~> 0.25"

  namespace = var.namespace
  stage     = var.stage
  name      = var.bot_name
  tags      = var.tags
}

# -----------------------------------------------------------------------------
# CloudWatch Log Group
# -----------------------------------------------------------------------------

resource "aws_cloudwatch_log_group" "this" {
  name              = "/ecs/${module.label.id}"
  retention_in_days = 14
  tags              = module.label.tags
}

# -----------------------------------------------------------------------------
# SSM Parameter Store — Secrets (SecureString, free tier)
# -----------------------------------------------------------------------------

resource "aws_ssm_parameter" "secrets" {
  for_each = var.secrets

  name        = "/${var.namespace}/${var.stage}/${var.bot_name}/${each.key}"
  description = "Secret for ${var.bot_name}: ${each.key}"
  type        = "SecureString"
  value       = each.value
  tags        = module.label.tags

  lifecycle {
    ignore_changes = [value]
  }
}

# -----------------------------------------------------------------------------
# IAM — Execution Role
# -----------------------------------------------------------------------------

data "aws_caller_identity" "current" {}

data "aws_iam_policy_document" "ecs_assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "execution" {
  name               = "${module.label.id}-exec"
  assume_role_policy = data.aws_iam_policy_document.ecs_assume.json
  tags               = module.label.tags
}

resource "aws_iam_role_policy_attachment" "execution" {
  role       = aws_iam_role.execution.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

# Execution role needs SSM read access to inject secrets at task launch
resource "aws_iam_role_policy" "execution_ssm" {
  count = length(var.secrets) > 0 ? 1 : 0

  name = "${module.label.id}-exec-ssm"
  role = aws_iam_role.execution.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "ssm:GetParameters",
          "ssm:GetParameter",
        ]
        Resource = "arn:aws:ssm:${var.region}:${data.aws_caller_identity.current.account_id}:parameter/${var.namespace}/${var.stage}/${var.bot_name}/*"
      },
      {
        Effect   = "Allow"
        Action   = ["kms:Decrypt"]
        Resource = "*"
        Condition = {
          StringEquals = {
            "kms:ViaService" = "ssm.${var.region}.amazonaws.com"
          }
        }
      }
    ]
  })
}

# -----------------------------------------------------------------------------
# IAM — Task Role
# -----------------------------------------------------------------------------

resource "aws_iam_role" "task" {
  name               = "${module.label.id}-task"
  assume_role_policy = data.aws_iam_policy_document.ecs_assume.json
  tags               = module.label.tags
}

# S3 access scoped to this bot's path prefix
resource "aws_iam_role_policy" "task_s3" {
  name = "${module.label.id}-s3"
  role = aws_iam_role.task.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
        Resource = "${var.s3_bucket_arn}/${var.bot_name}/*"
      },
      {
        Effect   = "Allow"
        Action   = ["s3:ListBucket"]
        Resource = var.s3_bucket_arn
        Condition = {
          StringLike = {
            "s3:prefix" = ["${var.bot_name}/*"]
          }
        }
      }
    ]
  })
}

# ECS Exec (SSM Messages) for debugging
resource "aws_iam_role_policy" "task_ssm" {
  name = "${module.label.id}-ssm"
  role = aws_iam_role.task.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "ssmmessages:CreateControlChannel",
          "ssmmessages:CreateDataChannel",
          "ssmmessages:OpenControlChannel",
          "ssmmessages:OpenDataChannel",
        ]
        Resource = "*"
      }
    ]
  })
}

# -----------------------------------------------------------------------------
# Security Group (per-bot, egress only)
# -----------------------------------------------------------------------------

resource "aws_security_group" "this" {
  name        = "${module.label.id}-ecs"
  description = "SG for ${var.bot_name} ECS task - egress only"
  vpc_id      = var.vpc_id

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
    description = "Allow all outbound"
  }

  tags = module.label.tags
}

# -----------------------------------------------------------------------------
# Container Definitions
# -----------------------------------------------------------------------------

locals {
  sidecar_total_cpu    = length(var.sidecar_containers) > 0 ? sum([for s in var.sidecar_containers : s.cpu]) : 0
  sidecar_total_memory = length(var.sidecar_containers) > 0 ? sum([for s in var.sidecar_containers : s.memory]) : 0

  main_cpu    = var.task_cpu - local.sidecar_total_cpu
  main_memory = var.task_memory - local.sidecar_total_memory

  # S3 path for this bot: s3://bucket/bot-name/
  s3_state_path = "${var.s3_bucket_name}/${var.bot_name}"

  # Injected env (S3 state info, always present)
  injected_env = {
    OPENAB_STATE_BUCKET = var.s3_bucket_name
    OPENAB_STATE_PREFIX = var.bot_name
  }

  # Merge: user env + injected env (user takes precedence)
  merged_env = merge(local.injected_env, var.environment)

  # Convert to ECS container environment format (plain text)
  container_env = [for k, v in local.merged_env : { name = k, value = v }]

  # Convert secrets to ECS container secrets format (SSM ARN references)
  container_secrets = [
    for k, param in aws_ssm_parameter.secrets : {
      name      = k
      valueFrom = param.arn
    }
  ]

  # Config file handling (base64 encode to avoid shell escaping issues)
  config_write_cmd = var.config_toml != "" ? "echo '${base64encode(var.config_toml)}' | base64 -d > /etc/openab/config.toml" : "true"

  main_container = {
    name      = "openab"
    image     = var.openab_image
    cpu       = local.main_cpu
    memory    = local.main_memory
    essential = true

    portMappings = []

    # Startup: write config → sync S3 state → trap SIGTERM → exec openab
    entryPoint = [
      "/bin/sh", "-c",
      join(" && ", compact([
        "mkdir -p /etc/openab /data",
        local.config_write_cmd,
        "aws s3 sync s3://${local.s3_state_path}/data/ /data/ --quiet 2>/dev/null || true",
        "trap 'aws s3 sync /data/ s3://${local.s3_state_path}/data/ --quiet' TERM INT",
        "exec /usr/local/bin/openab"
      ]))
    ]

    command = []

    environment = local.container_env
    secrets     = local.container_secrets

    logConfiguration = {
      logDriver = "awslogs"
      options = {
        "awslogs-group"         = aws_cloudwatch_log_group.this.name
        "awslogs-region"        = var.region
        "awslogs-stream-prefix" = "openab"
      }
    }
  }

  sidecar_defs = [
    for s in var.sidecar_containers : {
      name      = s.name
      image     = s.image
      cpu       = s.cpu
      memory    = s.memory
      essential = s.essential

      portMappings = s.port > 0 ? [{ containerPort = s.port, protocol = "tcp" }] : []
      command      = s.command
      entryPoint   = []
      environment  = [for k, v in s.environment : { name = k, value = v }]
      secrets      = []

      logConfiguration = {
        logDriver = "awslogs"
        options = {
          "awslogs-group"         = aws_cloudwatch_log_group.this.name
          "awslogs-region"        = var.region
          "awslogs-stream-prefix" = s.name
        }
      }
    }
  ]

  all_containers = concat([local.main_container], local.sidecar_defs)
}

# -----------------------------------------------------------------------------
# ECS Task Definition
# -----------------------------------------------------------------------------

resource "aws_ecs_task_definition" "this" {
  family                   = module.label.id
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = var.task_cpu
  memory                   = var.task_memory
  execution_role_arn       = aws_iam_role.execution.arn
  task_role_arn            = aws_iam_role.task.arn

  container_definitions = jsonencode(local.all_containers)

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "X86_64"
  }

  tags = module.label.tags
}

# -----------------------------------------------------------------------------
# ECS Service
# -----------------------------------------------------------------------------

resource "aws_ecs_service" "this" {
  name            = module.label.id
  cluster         = var.ecs_cluster_id
  task_definition = aws_ecs_task_definition.this.arn
  desired_count   = 1

  propagate_tags         = "SERVICE"
  enable_execute_command = true

  capacity_provider_strategy {
    capacity_provider = "FARGATE_SPOT"
    weight            = var.capacity_provider_strategy.fargate_spot_weight
    base              = var.capacity_provider_strategy.fargate_spot_base
  }

  capacity_provider_strategy {
    capacity_provider = "FARGATE"
    weight            = var.capacity_provider_strategy.fargate_weight
    base              = var.capacity_provider_strategy.fargate_base
  }

  network_configuration {
    subnets          = var.subnet_ids
    security_groups  = [aws_security_group.this.id]
    assign_public_ip = var.assign_public_ip
  }

  tags = module.label.tags
}
