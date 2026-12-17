output "container_id" {
  description = "Proxmox VE VMID of the provisioned OCI LXC container"
  value       = proxmox_virtual_environment_container.cloudflare_tunnel.id
}

output "hostname" {
  description = "Configured hostname of the OCI LXC container"
  value       = var.hostname
}

output "node_name" {
  description = "Proxmox VE node hosting the OCI LXC container"
  value       = proxmox_virtual_environment_container.cloudflare_tunnel.node_name
}

output "oci_image_id" {
  description = "Proxmox datastore volume ID of the pulled OCI image"
  value       = proxmox_oci_image.cloudflare_tunnel.id
}

output "ipv4_addresses" {
  description = "IPv4 addresses reported by the container network interfaces"
  value       = proxmox_virtual_environment_container.cloudflare_tunnel.ipv4
}
