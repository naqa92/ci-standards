terraform {
  required_version = ">= 1.5"
}

resource "terraform_data" "marker" {
  input = "ci-standards-fixture"
}

output "marker" {
  value = terraform_data.marker.output
}
