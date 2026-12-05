resource "random_password" "db" {
  length  = 24
  special = false
}

resource "aws_db_subnet_group" "db" {
  name       = "${local.name}-db"
  subnet_ids = module.vpc.private_subnets
}

# Solo los nodos del clúster pueden conectarse a PostgreSQL
resource "aws_security_group" "rds" {
  name        = "${local.name}-rds"
  description = "PostgreSQL solo desde los nodos de EKS"
  vpc_id      = module.vpc.vpc_id
}

resource "aws_vpc_security_group_ingress_rule" "rds_from_nodes" {
  security_group_id            = aws_security_group.rds.id
  referenced_security_group_id = module.eks.node_security_group_id
  from_port                    = 5432
  to_port                      = 5432
  ip_protocol                  = "tcp"
  description                  = "PostgreSQL desde nodos EKS"
}

# Los pods (AWS VPC CNI) salen con el SG de los nodos; EKS también adjunta el SG del clúster
resource "aws_vpc_security_group_ingress_rule" "rds_from_cluster_sg" {
  security_group_id            = aws_security_group.rds.id
  referenced_security_group_id = module.eks.cluster_primary_security_group_id
  from_port                    = 5432
  to_port                      = 5432
  ip_protocol                  = "tcp"
  description                  = "PostgreSQL desde SG primario del clúster"
}

resource "aws_db_instance" "main" {
  identifier             = "${local.name}-db"
  engine                 = "postgres"
  engine_version         = "16"
  instance_class         = "db.t4g.micro"
  allocated_storage      = 20
  storage_type           = "gp3"
  multi_az               = false
  db_name                = "chaparral"
  username               = "chaparral"
  password               = random_password.db.result
  db_subnet_group_name   = aws_db_subnet_group.db.name
  vpc_security_group_ids = [aws_security_group.rds.id]
  publicly_accessible    = false
  storage_encrypted      = true

  backup_retention_period = 0    # sin backups automáticos: no quedan snapshots tras el destroy
  skip_final_snapshot     = true # idem
  deletion_protection     = false
  apply_immediately       = true
}
