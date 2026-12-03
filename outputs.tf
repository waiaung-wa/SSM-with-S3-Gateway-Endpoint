output "vpc_id" {
  value = aws_vpc.main.id
}

output "ami_id" {
  value = data.aws_ami.ubuntu_no_ssm.id
}

output "instance_id" {
  value = aws_instance.ec2.id
}

output "instance_private_ip" {
  value = aws_instance.ec2.private_ip
}

output "s3_prefix_list_id" {
  value = data.aws_ec2_managed_prefix_list.s3.id
}

output "vpce_s3_gateway_id" {
  value = aws_vpc_endpoint.s3.id
}

output "start_session" {
  value = "aws ssm start-session --target ${aws_instance.ec2.id} --region ${var.region}"
}