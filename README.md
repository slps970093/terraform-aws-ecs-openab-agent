# OpenAB Multi-Bot on ECS Fargate Spot

Deploy multiple [OpenAB](https://github.com/openabdev/openab) bot instances on a **shared ECS Fargate Spot cluster** with S3 state backup — each bot has its own sidecar, env, secrets, and isolated S3 data path.

## Architecture

```
┌─────────────────────────────────────────────────────────────────────────┐
│                              AWS Cloud                                   │
│                                                                         │
│  ┌──────── ECS Cluster (shared) ────────────────────────────────────┐   │
│  │                                                                   │   │
│  │  ┌─── Bot: kiro-bot ──────────┐  ┌─── Bot: claude-slack ──────┐  │   │
│  │  │  ECS Service (Spot)        │  │  ECS Service (Spot)         │  │   │
│  │  │  ┌────────────────────┐    │  │  ┌────────────────────┐     │  │   │
│  │  │  │ openab (main)      │    │  │  │ openab (main)      │     │  │   │
│  │  │  │ Discord + Kiro     │    │  │  │ Slack + Claude     │     │  │   │
│  │  │  └────────────────────┘    │  │  ├────────────────────┤     │  │   │
│  │  │                            │  │  │ datadog (sidecar)   │     │  │   │
│  │  └────────────────────────────┘  │  └────────────────────┘     │  │   │
│  │                                   └────────────────────────────┘  │   │
│  └───────────────────────────────────────────────────────────────────┘   │
│                                                                         │
│  ┌─── S3 Bucket (shared) ──────────────────┐  ┌─── SSM Parameter ───┐  │
│  │  s3://bucket/kiro-bot/data/             │  │  Store (SecureStr)   │  │
│  │  s3://bucket/claude-slack/data/         │  │  /myorg/prod/kiro-…  │  │
│  │  s3://bucket/gemini-bot/data/           │  │  /myorg/prod/claude… │  │
│  └─────────────────────────────────────────┘  └──────────────────────┘  │
│                                                                         │
│  ┌──────────────┐  ┌──────────────────────────────────────────┐         │
│  │  CloudWatch  │  │  IAM Roles (per-bot)                     │         │
│  │  Logs        │  │  Exec: SSM read | Task: S3 + ECS Exec   │         │
│  └──────────────┘  └──────────────────────────────────────────┘         │
└─────────────────────────────────────────────────────────────────────────┘
```

## Features

- **Multi-bot on single cluster** — deploy N bots via a single `bots` map variable
- **Platform-agnostic** — Discord, Slack, Telegram, LINE, Feishu — just set the right env/secrets
- **Per-bot isolation** — each bot has its own ECS service, IAM roles, security group, and log group
- **Per-bot sidecar support** — attach any sidecar containers (monitoring, gateway, proxy)
- **Per-bot environment + secrets** — plain env vars + encrypted secrets via SSM Parameter Store
- **Shared S3 with path isolation** — one bucket, each bot's data at `s3://bucket/<bot-name>/data/`
- **SSM Parameter Store secrets** — free, KMS-encrypted, injected at task launch (not in task def)
- **Fargate Spot** — ~70% cost savings with automatic on-demand fallback
- **S3 state hooks** — pre_boot syncs from S3, SIGTERM syncs back to S3
- **ECS Exec** — debug any bot with `aws ecs execute-command`
- **No VPC creation** — uses your existing VPC and subnets

## Prerequisites

- An existing VPC with public subnets
- Terraform >= 1.5
- AWS CLI configured

## Quick Start

```bash
# 1. Copy and edit config
cp terraform.tfvars.example terraform.tfvars

# 2. Fill in your vpc_id, subnet_ids, and bot configs

# 3. Deploy
terraform init
terraform plan
terraform apply
```

## Bot Configuration

Each bot has two maps:

```hcl
bots = {
  my-bot = {
    # Plain text (visible in task definition)
    environment = {
      OPENAB_AGENT_TYPE       = "kiro"
      OPENAB_ALLOWED_CHANNELS = "123456789"
    }

    # Encrypted in SSM Parameter Store (never in task def)
    secrets = {
      DISCORD_BOT_TOKEN = "actual-token-value"
    }
  }
}
```

**Where secrets are stored:**
```
SSM Parameter Store:
  /<namespace>/<stage>/<bot-name>/DISCORD_BOT_TOKEN  (SecureString)
  /<namespace>/<stage>/<bot-name>/ANTHROPIC_API_KEY   (SecureString)
```

ECS reads from SSM at task launch → injects into container env → never stored in task definition.

## Adding a New Bot

Add an entry to `bots` map:

```hcl
bots = {
  new-bot = {
    environment = {
      OPENAB_AGENT_TYPE = "codex"
    }
    secrets = {
      DISCORD_BOT_TOKEN = "token"
      OPENAI_API_KEY    = "sk-..."
    }
    sidecar_containers = [
      {
        name        = "otel-collector"
        image       = "otel/opentelemetry-collector:latest"
        cpu         = 64
        memory      = 128
        port        = 4317
        essential   = false
        environment = {}
        command     = []
      }
    ]
  }
}
```

Run `terraform apply` — new service created without affecting other bots.

## Removing a Bot

Remove the entry and run `terraform apply`. Service, task def, IAM roles, SG, log group, and SSM parameters will be destroyed. S3 data remains until manually deleted.

## Cost Estimate (per bot)

| Resource | Monthly Cost |
|----------|-------------|
| ECS Fargate Spot (0.5 vCPU / 1 GB) | ~$6 |
| Public IP | $3.75 |
| SSM Parameter Store | $0 (free) |
| S3 state backup | < $0.01 |
| CloudWatch Logs | < $1 |
| **Per-bot total** | **~$10** |

> 3 bots ≈ $30/month. Cluster and SSM are free.

## Security Notes

- **SSM SecureString**: All secrets encrypted with AWS-managed KMS key (free). Per-bot IAM scoping ensures bots can't read each other's secrets.
- **Terraform state**: Contains SSM parameter values. Use a remote backend with encryption (S3 + DynamoDB) and restrict access.
- **tfvars**: Never commit `terraform.tfvars`. It's in `.gitignore`.
- **IAM isolation**: Each bot's execution role can only read SSM params under its own path (`/<namespace>/<stage>/<bot-name>/*`).

## Notes

- **Fargate Spot**: Tasks may be interrupted (2-min warning). State is auto-backed up to S3.
- **Public subnets**: `assign_public_ip = true` avoids NAT Gateway costs ($32+/month).
- **S3 path isolation**: IAM policies scope each bot to `s3://bucket/<bot-name>/*`.
- **Scaling**: Each bot runs `desired_count = 1`. Modify the module for horizontal scaling.
- **Updates**: Change `openab_image` tag and `terraform apply` to deploy new version.
