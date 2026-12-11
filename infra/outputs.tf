output "app_url" {
  description = "URL of the web service behind the load balancer."
  value       = module.web_service.app_url
}

output "alb_dns_name" {
  description = "DNS name of the Application Load Balancer."
  value       = module.web_service.alb_dns_name
}

output "vpc_id" {
  description = "ID of the VPC."
  value       = module.network.vpc_id
}

output "instance_id" {
  description = "ID of the web server EC2 instance (connect with Session Manager)."
  value       = module.web_service.instance_id
}
