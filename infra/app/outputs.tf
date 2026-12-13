output "url" {
  description = "The app's own address (before any custom domain)."
  value       = "https://${azurerm_container_app.site.ingress[0].fqdn}"
}

output "image" {
  description = "The image that is running, so a plan can compare against it."
  value       = var.image
}
