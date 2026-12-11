module "network" {
  source = "./modules/network"

  name             = var.project_name
  cidr_block       = var.vpc_cidr
  azs              = var.azs
  nat_gateway_mode = var.nat_gateway_mode
}

module "web_service" {
  source = "./modules/web-service"

  name              = var.project_name
  vpc_id            = module.network.vpc_id
  public_subnet_ids = module.network.public_subnet_ids
  private_subnet_id = module.network.private_subnet_ids[0]
  instance_type     = var.instance_type
  allowed_cidrs     = var.allowed_cidrs
  certificate_arn   = var.certificate_arn
}
