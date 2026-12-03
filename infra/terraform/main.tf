provider "aws" {
  region              = "ap-southeast-2"
  allowed_account_ids = [var.aws_account_id]
  default_tags {
    tags = {
      Project   = "VoteSpace"
      ManagedBy = "Terraform"
    }
  }
}

data "aws_availability_zones" "available" {
  state = "available"
}

data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"] # Canonical
  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*"]
  }
  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
  filter {
    name   = "architecture"
    values = ["x86_64"]
  }
}

resource "aws_vpc" "votespace" {
  cidr_block           = "10.42.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = { Name = "votespace-vpc" }
}

resource "aws_subnet" "public" {
  vpc_id                  = aws_vpc.votespace.id
  cidr_block              = "10.42.1.0/24"
  availability_zone       = data.aws_availability_zones.available.names[0]
  map_public_ip_on_launch = true
  tags                    = { Name = "votespace-public" }
}

resource "aws_internet_gateway" "votespace" {
  vpc_id = aws_vpc.votespace.id
  tags   = { Name = "votespace-internet" }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.votespace.id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.votespace.id
  }
  tags = { Name = "votespace-public" }
}

resource "aws_route_table_association" "public" {
  subnet_id      = aws_subnet.public.id
  route_table_id = aws_route_table.public.id
}

resource "aws_security_group" "votespace" {
  name_prefix = "votespace-"
  description = "VoteSpace web ports and SSH from Jenkins network only"
  vpc_id      = aws_vpc.votespace.id
  tags        = { Name = "votespace-sg" }
}

resource "aws_vpc_security_group_ingress_rule" "ssh" {
  security_group_id = aws_security_group.votespace.id
  cidr_ipv4         = var.ssh_allowed_cidr
  ip_protocol       = "tcp"
  from_port         = 22
  to_port           = 22
  description       = "SSH from the Jenkins network"
}

resource "aws_vpc_security_group_ingress_rule" "frontend" {
  security_group_id = aws_security_group.votespace.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 3000
  to_port           = 3000
  description       = "VoteSpace frontend"
}

resource "aws_vpc_security_group_ingress_rule" "backend" {
  security_group_id = aws_security_group.votespace.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 5000
  to_port           = 5000
  description       = "API called by the frontend browser"
}

resource "aws_vpc_security_group_egress_rule" "outbound" {
  security_group_id = aws_security_group.votespace.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}

resource "aws_key_pair" "ansible" {
  key_name_prefix = "votespace-ansible-"
  public_key      = file(var.ssh_public_key_path)
}

resource "aws_instance" "votespace" {
  ami                         = data.aws_ami.ubuntu.id
  instance_type               = "t3.medium"
  subnet_id                   = aws_subnet.public.id
  vpc_security_group_ids      = [aws_security_group.votespace.id]
  associate_public_ip_address = true
  key_name                    = aws_key_pair.ansible.key_name

  root_block_device {
    volume_size           = 30
    volume_type           = "gp3"
    encrypted             = true
    delete_on_termination = true
  }

  credit_specification {
    cpu_credits = "standard"
  }

  metadata_options {
    http_tokens = "required"
  }

  lifecycle {
    # A newer Ubuntu image must not replace a server holding MongoDB data.
    ignore_changes = [ami]
  }

  depends_on = [aws_route_table_association.public]
  tags       = { Name = "votespace-server" }
}
