variable "name" {
  description = "Prefix for resource names"
  type        = string
}

variable "vpc_cidr" {
  type    = string
  default = "10.0.0.0/16"
}

variable "az_count" {
  type    = number
  default = 2
}

variable "app_port" {
  description = "Port the ALB forwards to"
  type        = number
  default     = 80
}