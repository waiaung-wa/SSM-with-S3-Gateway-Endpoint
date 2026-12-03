# ---------------- VPC ----------------
resource "aws_vpc" "main" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "${var.project}-vpc"
  }
}

# ---------------- Private Subnet ----------------
resource "aws_subnet" "private" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = var.private_subnet_cidr
  availability_zone       = "${var.region}a"
  map_public_ip_on_launch = false

  tags = {
    Name = "${var.project}-private-subnet"
  }
}

# ---------------- Private Route Table ----------------
resource "aws_route_table" "private" {
  vpc_id = aws_vpc.main.id

  tags = {
    Name = "${var.project}-private-rt"
  }
}

resource "aws_route_table_association" "private" {
  subnet_id      = aws_subnet.private.id
  route_table_id = aws_route_table.private.id
}

# ---------------- IAM ----------------
resource "aws_iam_role" "ssm" {
  name = "${var.project}-ssm-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          Service = "ec2.amazonaws.com"
        }
        Action = "sts:AssumeRole"
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "ssm_core" {
  role       = aws_iam_role.ssm.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "ssm" {
  name = "${var.project}-ssm-instance-profile"
  role = aws_iam_role.ssm.name
}

# ---------------- Security Group: VPC Endpoints ----------------
resource "aws_security_group" "vpce" {
  name        = "${var.project}-vpce-sg"
  description = "Allow HTTPS from inside the VPC to the interface endpoints"
  vpc_id      = aws_vpc.main.id

  tags = {
    Name = "${var.project}-vpce-sg"
  }
}

resource "aws_vpc_security_group_ingress_rule" "vpce_https" {
  security_group_id = aws_security_group.vpce.id
  cidr_ipv4         = var.vpc_cidr
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

# ---------------- Security Group: EC2 ----------------
resource "aws_security_group" "ec2" {
  name        = "${var.project}-ec2-sg"
  description = "No inbound. Outbound HTTPS to the VPC endpoints and S3 only."
  vpc_id      = aws_vpc.main.id

  tags = {
    Name = "${var.project}-ec2-sg"
  }
}

# Outbound 1: HTTPS to the interface endpoints (SSM session)
resource "aws_vpc_security_group_egress_rule" "ec2_to_vpce" {
  security_group_id            = aws_security_group.ec2.id
  referenced_security_group_id = aws_security_group.vpce.id
  ip_protocol                  = "tcp"
  from_port                    = 443
  to_port                      = 443
}

# Outbound 2: HTTPS to S3 (download the agent through the gateway endpoint)
resource "aws_vpc_security_group_egress_rule" "ec2_to_s3" {
  security_group_id = aws_security_group.ec2.id
  prefix_list_id    = data.aws_ec2_managed_prefix_list.s3.id
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

# ---------------- S3 Gateway Endpoint ----------------
resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.main.id
  service_name      = "com.amazonaws.${var.region}.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = [aws_route_table.private.id]

  tags = {
    Name = "${var.project}-vpce-s3-gateway"
  }
}

# ---------------- Interface Endpoints ----------------
resource "aws_vpc_endpoint" "ssm" {
  vpc_id              = aws_vpc.main.id
  service_name        = "com.amazonaws.${var.region}.ssm"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = [aws_subnet.private.id]
  security_group_ids  = [aws_security_group.vpce.id]
  private_dns_enabled = true

  tags = {
    Name = "${var.project}-vpce-ssm"
  }
}

resource "aws_vpc_endpoint" "ssmmessages" {
  vpc_id              = aws_vpc.main.id
  service_name        = "com.amazonaws.${var.region}.ssmmessages"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = [aws_subnet.private.id]
  security_group_ids  = [aws_security_group.vpce.id]
  private_dns_enabled = true

  tags = {
    Name = "${var.project}-vpce-ssmmessages"
  }
}

resource "aws_vpc_endpoint" "ec2messages" {
  vpc_id              = aws_vpc.main.id
  service_name        = "com.amazonaws.${var.region}.ec2messages"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = [aws_subnet.private.id]
  security_group_ids  = [aws_security_group.vpce.id]
  private_dns_enabled = true

  tags = {
    Name = "${var.project}-vpce-ec2messages"
  }
}

# ---------------- EC2 ----------------
resource "aws_instance" "ec2" {
  ami                         = data.aws_ami.ubuntu_no_ssm.id
  instance_type               = var.instance_type
  subnet_id                   = aws_subnet.private.id
  vpc_security_group_ids      = [aws_security_group.ec2.id]
  iam_instance_profile        = aws_iam_instance_profile.ssm.name
  associate_public_ip_address = false

  user_data = <<-EOF
    #!/bin/bash
    exec > /var/log/user-data.log 2>&1
    set -x

    echo "Checking internet (expected to FAIL)..."
    ping -c2 -W2 8.8.8.8 || echo "No internet, as designed"

    URL="https://s3.${var.region}.amazonaws.com/amazon-ssm-${var.region}/latest/debian_amd64/amazon-ssm-agent.deb"

    for i in $(seq 1 30); do
      wget -q -O /tmp/amazon-ssm-agent.deb "$URL" && break
      echo "Download attempt $i failed, retrying in 5 seconds..."
      sleep 5
    done

    if [ ! -s /tmp/amazon-ssm-agent.deb ]; then
      echo "FAILED: could not download the agent. Check the S3 gateway endpoint route and the S3 prefix list egress rule."
      exit 1
    fi

    dpkg -i /tmp/amazon-ssm-agent.deb
    systemctl enable --now amazon-ssm-agent
    systemctl is-active amazon-ssm-agent

    echo "SUCCESS: SSM agent installed from S3 with no internet access"
  EOF

  tags = {
    Name = "${var.project}-ec2"
  }

  depends_on = [
    aws_vpc_endpoint.s3,
    aws_vpc_endpoint.ssm,
    aws_vpc_endpoint.ssmmessages,
    aws_vpc_endpoint.ec2messages,
  ]
}
