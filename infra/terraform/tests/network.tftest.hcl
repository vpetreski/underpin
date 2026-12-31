mock_provider "aws" {
  source = "./tests/mocks"
}

run "network" {
  module {
    source = "./modules/network"
  }

  variables {
    name   = "underpin"
    region = "us-east-1"
    zones  = ["us-east-1a", "us-east-1b"]
  }

  assert {
    condition     = alltrue([for subnet in concat(values(aws_subnet.private), values(aws_subnet.database)) : subnet.map_public_ip_on_launch != true])
    error_message = "PUBLIC: a subnet gives out public addresses."
  }

  assert {
    condition = (
      aws_route.out.route_table_id == aws_route_table.private.id && aws_route.out.nat_gateway_id == aws_nat_gateway.this.id && aws_route.out.gateway_id == null &&
      alltrue([for association in aws_route_table_association.database : association.route_table_id == aws_route_table.database.id])
    )
    error_message = "PUBLIC: the database subnets have a way out, or the pods have a way in."
  }

  assert {
    condition     = length(output.private_subnet_ids) == 2 && length(output.database_subnet_ids) == 2
    error_message = "LOSS: everything stands in one zone."
  }
}
