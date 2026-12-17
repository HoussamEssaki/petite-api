# Bonus — infrastructure en Terraform.
#
# Un seul `terraform apply` : crée le cluster kind, construit l'image,
# la charge dans le cluster et applique les manifestes Kubernetes.
# Les fichiers YAML de k8s/ restent l'unique description de l'application
# (pas de duplication en HCL qui pourrait diverger).
#
# Compromis assumé : `local-exec` est simple et efficace ici, mais
# Terraform ne suit pas l'état de chaque objet Kubernetes et ne détecte
# pas leur dérive. En production, on passerait à un provider Kubernetes
# ou à du GitOps (Argo CD / Flux) sur un cluster managé.

terraform {
  required_version = ">= 1.6"

  required_providers {
    kind = {
      source  = "tehcyx/kind"
      version = "0.13.0"
    }
  }

  # État local : adapté à cet exercice. En équipe, backend distant
  # chiffré avec verrouillage (S3 + DynamoDB, GCS, Terraform Cloud...).
  # Le fichier d'état ne doit jamais être commité.
}

provider "kind" {}

locals {
  root  = abspath("${path.module}/..")
  image = "petite-api:local" # doit correspondre à k8s/deployment.yaml
  # Toute modification du code, ou des manifestes
  # relance le déploiement.
  sources = concat(
    ["Dockerfile", "requirements.txt"],
    tolist(fileset(local.root, "app/**/*.py")),
    tolist(fileset(local.root, "k8s/*.yaml")),
  )
  source_hash = sha1(join("", [for f in local.sources : filesha1("${local.root}/${f}")]))
}

resource "kind_cluster" "this" {
  name           = var.cluster_name
  wait_for_ready = true
}

resource "terraform_data" "deploy" {
  triggers_replace = [kind_cluster.this.id, local.source_hash]

  provisioner "local-exec" {
    working_dir = local.root
    environment = {
      KUBECONFIG = kind_cluster.this.kubeconfig_path
    }
    command = <<-EOT
      set -e
      docker build -t ${local.image} .
      kind load docker-image ${local.image} --name ${var.cluster_name}
      kubectl apply -k k8s/
      kubectl -n petite-api rollout restart deployment/petite-api
      kubectl -n petite-api rollout status deployment/petite-api --timeout=120s
    EOT
  }
}
