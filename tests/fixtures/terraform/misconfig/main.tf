terraform {
  required_providers {
    kubernetes = {
      source = "hashicorp/kubernetes"
    }
  }
}

resource "kubernetes_pod_v1" "privileged" {
  metadata {
    name = "fixture"
  }
  spec {
    container {
      name  = "app"
      image = "busybox"
      security_context {
        privileged = true
      }
    }
  }
}
