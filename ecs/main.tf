terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

variable "region" {
  default = "us-east-1"
}

provider "aws" {
  region     = var.region
  access_key = "test"
  secret_key = "test"

  skip_credentials_validation = true
  skip_metadata_api_check     = true
  skip_requesting_account_id  = true
  s3_use_path_style           = true

  endpoints {
    ec2   = "http://localhost:4566"
    ecs   = "http://localhost:4566"
    ecr   = "http://localhost:4566"
    elbv2 = "http://localhost:4566"
    iam   = "http://localhost:4566"
    sts   = "http://localhost:4566"
  }
}

# ---------- Network + ALB (from the module) ----------
module "network" {
  source   = "../modules/network"
  name     = "ecs-demo"
  app_port = 80
}

# ---------- ECR ----------
resource "aws_ecr_repository" "app" {
  name         = "simple-page"
  force_delete = true
}

# ---------- Task security group ----------
resource "aws_security_group" "ecs" {
  name   = "ecs-demo-task-sg"
  vpc_id = module.network.vpc_id

  ingress {
    from_port       = 80
    to_port         = 80
    protocol        = "tcp"
    security_groups = [module.network.alb_security_group_id]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

# ---------- ECS ----------
resource "aws_iam_role" "task_execution" {
  name = "ecs-demo-task-execution"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "ecs-tasks.amazonaws.com" }
    }]
  })
}

resource "aws_iam_role_policy_attachment" "task_execution" {
  role       = aws_iam_role.task_execution.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

resource "aws_ecs_cluster" "main" {
  name = "ecs-demo-cluster"
}

resource "aws_ecs_task_definition" "app" {
  family                   = "ecs-demo-task"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = 256
  memory                   = 512
  execution_role_arn       = aws_iam_role.task_execution.arn

  container_definitions = jsonencode([{
    name         = "web"
    image        = "${aws_ecr_repository.app.repository_url}:latest"
    essential    = true
    portMappings = [{ containerPort = 80, protocol = "tcp" }]
  }])
}

resource "aws_ecs_service" "app" {
  name            = "ecs-demo-service"
  cluster         = aws_ecs_cluster.main.id
  task_definition = aws_ecs_task_definition.app.arn
  desired_count   = 2
  launch_type     = "FARGATE"

  network_configuration {
    subnets          = module.network.private_subnet_ids
    security_groups  = [aws_security_group.ecs.id]
    assign_public_ip = false # private tasks; they reach ECR through the NAT gateway
  }

  load_balancer {
    target_group_arn = module.network.target_group_arn
    container_name   = "web"
    container_port   = 80
  }

  depends_on = [module.network]
}

# ---------- Outputs ----------
output "ecr_repo_url" {
  value = aws_ecr_repository.app.repository_url
}

output "alb_url" {
  value = "http://${module.network.alb_dns_name}"
}