terraform {
  required_version = ">= 1.5"
}

resource "terraform_data" "marker" {
  input = terraform_data.absent.output
}
