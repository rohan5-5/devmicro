# Terraform Backend Configuration
# This file should be created manually before running terraform init
# Run: aws s3 mb s3://microservices-terraform-state-<your-account-id>
# Run: aws dynamodb create-table --table-name terraform-state-lock --attribute-definitions AttributeName=LockID,AttributeType=S --key-schema AttributeName=LockID,KeyType=HASH --provisioned-throughput ReadCapacityUnits=5,WriteCapacityUnits=5

terraform {
  backend "s3" {
    bucket         = "microservices-terraform-state"
    key            = "terraform.tfstate"
    region         = "us-east-1"
    encrypt        = true
    dynamodb_table = "terraform-state-lock"
  }
}
