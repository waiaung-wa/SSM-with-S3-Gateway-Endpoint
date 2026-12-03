variable "region" {
  type    = string
  default = "eu-west-1" # Ireland
}

variable "project" {
  type    = string
  default = "wai"
}

variable "vpc_cidr" {
  type    = string
  default = "192.168.0.0/16"
}

variable "private_subnet_cidr" {
  type    = string
  default = "192.168.2.0/24"
}

variable "instance_type" {
  type    = string
  default = "t3.micro"
}