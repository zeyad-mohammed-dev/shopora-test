# ==============================================================================
# NETWORKING MODULE
# A dedicated VPC with public + private subnets across 3 AZs, an Internet
# Gateway, NAT Gateway(s) and route tables. EKS nodes and the in-cluster DBs sit
# in the private subnets; the ALB (created later by the Load Balancer Controller)
# lives in the public subnets.
#
# Subnet tags (kubernetes.io/role/elb | internal-elb) tell the AWS LB Controller
# where to place internet-facing vs internal load balancers.
# ==============================================================================

# ---------------------------------------------------------------- VPC --------
resource "aws_vpc" "main" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true # EKS + ALB controller require DNS
  enable_dns_hostnames = true

  tags = {
    Name = "${var.project_name}-${var.environment}-vpc"
  }
}

# ---------------------------------------------------- Internet Gateway --------
resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id

  tags = { Name = "${var.project_name}-${var.environment}-igw" }
}

# --------------------------------------------------------- Public subnets -----
resource "aws_subnet" "public" {
  count                   = var.public_subnets_count
  vpc_id                  = aws_vpc.main.id
  cidr_block              = cidrsubnet(var.vpc_cidr, 8, count.index)
  availability_zone       = var.availability_zones[count.index]
  map_public_ip_on_launch = true

  tags = merge({
    Name = "${var.project_name}-${var.environment}-public-${count.index}"
    }, {
    # tells the AWS LB Controller: place internet-facing ALBs here
    "kubernetes.io/role/elb" = "1"
  })
}

# -------------------------------------------------------- Private subnets -----
resource "aws_subnet" "private" {
  count             = var.private_subnets_count
  vpc_id            = aws_vpc.main.id
  cidr_block        = cidrsubnet(var.vpc_cidr, 8, count.index + var.public_subnets_count)
  availability_zone = var.availability_zones[count.index]

  tags = merge({
    Name = "${var.project_name}-${var.environment}-private-${count.index}"
    }, {
    # tells the AWS LB Controller: place internal ALBs here
    "kubernetes.io/role/internal-elb" = "1"
  })
}

# ----------------------------------------------------------- Route tables -----
resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.main.id
  }

  tags = { Name = "${var.project_name}-${var.environment}-public-rt" }
}

resource "aws_route_table_association" "public" {
  count          = var.public_subnets_count
  route_table_id = aws_route_table.public.id
  subnet_id      = aws_subnet.public[count.index].id
}

# ------------------------------------------------------- NAT Gateway(s) -------
# One EIP + one NAT per requested AZ (default 1 = single-NAT, cheaper for dev).
resource "aws_eip" "nat" {
  count  = var.nat_gateway_count
  domain = "vpc"

  tags = { Name = "${var.project_name}-${var.environment}-nat-eip-${count.index}" }

  depends_on = [aws_internet_gateway.main]
}

resource "aws_nat_gateway" "main" {
  count         = var.nat_gateway_count
  allocation_id = aws_eip.nat[count.index].id
  subnet_id     = aws_subnet.public[count.index].id

  tags = { Name = "${var.project_name}-${var.environment}-nat-${count.index}" }

  depends_on = [aws_internet_gateway.main]
}

# Private route tables: each private subnet egresses through a NAT Gateway.
# With nat_gateway_count=1 every private subnet shares NAT #0; with 3 they
# spread one-per-AZ (modulo) for high availability.
resource "aws_route_table" "private" {
  count  = var.private_subnets_count
  vpc_id = aws_vpc.main.id

  route {
    cidr_block     = "0.0.0.0/0"
    nat_gateway_id = aws_nat_gateway.main[count.index % var.nat_gateway_count].id
  }

  tags = { Name = "${var.project_name}-${var.environment}-private-rt-${count.index}" }
}

resource "aws_route_table_association" "private" {
  count          = var.private_subnets_count
  route_table_id = aws_route_table.private[count.index].id
  subnet_id      = aws_subnet.private[count.index].id
}
