# Testing & Validation Process

`lab-cloudflare-tunnel` uses a 3-tier testing process for container and Kubernetes workloads, alongside validation tasks for OpenTofu and IaC security scanning.

```text
┌─────────────────────────┐     ┌─────────────────────────┐     ┌─────────────────────────┐
│ Tier 1: Local Container │ ──> │ Tier 2: Podman Play     │ ──> │ Tier 3: K8s Cluster     │
│ Fast local test         │     │ Validate K8s manifests  │     │ Live Helm verification  │
│ (compose.yml)           │     │ (podman play kube)      │     │ (helm install)          │
└─────────────────────────┘     └─────────────────────────┘     └─────────────────────────┘
```

---

## Tier 1: Local Compose Test (`compose.yml`)

```sh
export TUNNEL_TOKEN="<YOUR_CLOUDFLARE_TUNNEL_TOKEN>"
mise run compose
mise run logs
mise run down
```

---

## Tier 2: Local Kubernetes Manifest Testing (`mise run play`)

Render and validate the Helm chart manifests locally with `podman play kube`:

```sh
# Lint chart and render templates
mise run helm-l
mise run helm-t

# Play rendered manifests locally
mise run play

# Inspect running pods
podman pod ps

# Teardown played pods
mise run play-d
```

---

## Tier 3: Live Kubernetes Cluster Verification & Troubleshooting

Check that the pod passes PSA `restricted` admission and connects to Cloudflare's edge:

```sh
# Verify namespace PSS labels
kubectl get ns cloudflared --show-labels

# Check pod status (should become Running and pass /ready liveness probe)
kubectl -n cloudflared get pods -l app.kubernetes.io/name=cloudflare-tunnel

# Inspect events if the pod fails to schedule or start
kubectl -n cloudflared describe pod -l app.kubernetes.io/name=cloudflare-tunnel

# Stream cloudflared connection logs
kubectl -n cloudflared logs -l app.kubernetes.io/name=cloudflare-tunnel -f
```

You can also inspect the local `/ready` and Prometheus metrics endpoint via port-forwarding:

```sh
kubectl -n cloudflared port-forward deploy/cloudflare-tunnel 2000:2000
curl http://localhost:2000/ready
```

---

## OpenTofu, Ansible, and IaC Validation

Before applying changes to Proxmox VE or opening a PR, run the full validation suite:

```sh
mise run tofu-fmt
mise run tofu-init
mise run tofu-validate
mise run tofu-plan
mise run trivy-config
mise run check
```
