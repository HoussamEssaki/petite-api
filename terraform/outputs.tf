output "kubeconfig_path" {
  description = "Kubeconfig du cluster créé"
  value       = kind_cluster.this.kubeconfig_path
}

output "cluster_name" {
  description = "Nom du cluster kind"
  value       = kind_cluster.this.name
}

output "port_forward_command" {
  description = "Commande pour joindre l'API depuis votre poste"
  value       = "kubectl -n petite-api port-forward service/petite-api 8080:80  # puis http://127.0.0.1:8080/docs"
}
