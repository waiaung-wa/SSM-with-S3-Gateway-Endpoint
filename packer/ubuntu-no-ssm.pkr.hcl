packer {
  required_plugins {
    amazon = {
      version = ">= 1.3.0"
      source  = "github.com/hashicorp/amazon"
    }
  }
}

variable "region" {
  type    = string
  default = "eu-west-1"
}

# ---------- Source: which base AMI and how to build ----------
source "amazon-ebs" "ubuntu" {
  region        = var.region
  instance_type = "t3.micro"
  ssh_username  = "ubuntu"
  ami_name      = "wai-ubuntu-no-ssm-agent-{{timestamp}}"

  source_ami_filter {
    filters = {
      name                = "ubuntu/images/hvm-ssd/ubuntu-jammy-22.04-amd64-server-*"
      root-device-type    = "ebs"
      virtualization-type = "hvm"
    }
    owners      = ["099720109477"] # Canonical
    most_recent = true
  }

  tags = {
    Name      = "wai-ubuntu-no-ssm-agent"
    Owner     = "Wai Aung"
    ManagedBy = "Packer"
  }
}

# ---------- Build: what to do inside the temporary instance ----------
build {
  sources = ["source.amazon-ebs.ubuntu"]

  provisioner "shell" {
    inline = [
      "echo 'Waiting for snapd to be ready...'",
      "sudo snap wait system seed.loaded",
      "echo 'Removing the SSM agent snap...'",
      "sudo snap remove --purge amazon-ssm-agent",
      "if snap list amazon-ssm-agent; then echo 'ERROR: SSM agent still installed'; exit 1; fi",
      "echo 'SUCCESS: SSM agent removed'"
    ]
  }

  post-processor "manifest" {
    output = "manifest.json"
  }
}
