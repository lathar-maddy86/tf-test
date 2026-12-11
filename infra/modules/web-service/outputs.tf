output "alb_dns_name" {
  description = "DNS name of the Application Load Balancer."
  value       = aws_lb.this.dns_name
}

output "app_url" {
  description = "URL of the web service (https when a certificate is configured, otherwise http)."
  value       = "${local.https_enabled ? "https" : "http"}://${aws_lb.this.dns_name}"
}

output "instance_id" {
  description = "ID of the EC2 instance."
  value       = aws_instance.this.id
}

output "target_group_arn" {
  description = "ARN of the target group the instance is registered in."
  value       = aws_lb_target_group.this.arn
}
