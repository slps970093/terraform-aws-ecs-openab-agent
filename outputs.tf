# =============================================================================
# Root Module Outputs
# =============================================================================

# Shared
output "ecs_cluster_arn" {
  description = "ARN of the shared ECS cluster"
  value       = aws_ecs_cluster.this.arn
}

output "ecs_cluster_name" {
  description = "Name of the shared ECS cluster"
  value       = aws_ecs_cluster.this.name
}

output "s3_state_bucket" {
  description = "Name of the shared S3 state bucket"
  value       = aws_s3_bucket.state.id
}

# Per-bot outputs
output "bots" {
  description = "Per-bot deployment details"
  value = {
    for name, bot in module.bot : name => {
      service_name       = bot.service_name
      task_definition    = bot.task_definition_arn
      security_group_id  = bot.security_group_id
      log_group          = bot.log_group_name
      s3_state_path      = bot.s3_state_path
      execution_role_arn = bot.execution_role_arn
      task_role_arn      = bot.task_role_arn
    }
  }
}
