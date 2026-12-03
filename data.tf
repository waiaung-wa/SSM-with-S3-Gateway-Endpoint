# Our own Packer AMI (Ubuntu 22.04 with the SSM agent removed)
data "aws_ami" "ubuntu_no_ssm" {
  most_recent = true
  owners      = ["self"]

  filter {
    name   = "name"
    values = ["wai-ubuntu-no-ssm-agent-*"]
  }

  filter {
    name   = "state"
    values = ["available"]
  }
}

# AWS-managed list of S3 IP ranges in this region
data "aws_ec2_managed_prefix_list" "s3" {
  name = "com.amazonaws.${var.region}.s3"
}