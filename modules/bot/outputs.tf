# =============================================================================
# modules/bot — Outputs
# =============================================================================

output "service_name" {
  description = "ECS service name"
  value       = aws_ecs_service.this.name
}

output "task_definition_arn" {
  description = "Task definition ARN"
  value       = aws_ecs_task_definition.this.arn
}

output "security_group_id" {
  description = "Security group ID"
  value       = aws_security_group.this.id
}

output "execution_role_arn" {
  description = "Execution role ARN"
  value       = aws_iam_role.execution.arn
}

output "task_role_arn" {
  description = "Task role ARN"
  value       = aws_iam_role.task.arn
}

output "log_group_name" {
  description = "CloudWatch log group name"
  value       = aws_cloudwatch_log_group.this.name
}

output "s3_state_path" {
  description = "S3 path for this bot's state data"
  value       = "s3://${var.s3_bucket_name}/${var.bot_name}/"
}
