# Deployment Methods

`lab-cloudflare-tunnel` keeps [`deploy/helm/`](../deploy/helm/) as the **single source of truth** for the remotely managed `cloudflared` workload, while organizing target-specific tooling under [`deploy/`](../deploy/) alongside a root [`compose.yml`](../compose.yml) for fast local testing.

## Overview

| Method | Path | Target Environment |
|---|---|---|
| **Podman / Docker Compose** | [`compose.yml`](../compose.yml) | Local workstation / container runtime |
| **Helm Chart** | [`deploy/helm/`](../deploy/helm/) | Kubernetes clusters (and OCI chart source for Quadlet `.kube`) |
| **OpenTofu + Ansible (Proxmox LXC)** | [`deploy/tofu/proxmox/quadlets/`](../deploy/tofu/proxmox/quadlets/) | Self-contained, OCI-publishable Proxmox LXC module with bundled Ansible (`ansible/`) |
| **OpenTofu (Proxmox Native OCI)** | [`deploy/tofu/proxmox/oci/`](../deploy/tofu/proxmox/oci/) | Experimental Proxmox VE 9.1+ native OCI-to-LXC (no Ansible/Podman; single `cloudflared` image) |

---

## 1. Local Compose Test (`compose.yml`)

```sh
export TUNNEL_TOKEN="<YOUR_CLOUDFLARE_TUNNEL_TOKEN>"
mise run compose
mise run logs
mise run down
```

---

## 2. Kubernetes via Helm (`deploy/helm/`)

### Prerequisites

1. **Cloudflare Zero Trust Tunnel**:
   - In the Cloudflare Zero Trust Dashboard, go to **Networks > Tunnels** and create a **Cloudflared** tunnel.
   - Copy the **Tunnel Token** (starts with `eyJ...`).
2. **Kubernetes Namespace (`cloudflared`)**:
   - Create the `cloudflared` namespace and enforce `restricted` PSS:
     ```sh
     kubectl create namespace cloudflared
     kubectl label namespace cloudflared \
       pod-security.kubernetes.io/enforce=restricted \
       pod-security.kubernetes.io/enforce-version=latest
     ```
3. **Native Kubernetes Secret (`tunnel-token`)**:
   - Create the `tunnel-token` Secret in the `cloudflared` namespace (the chart defaults to Secret name `"tunnel-token"` when `secret.existingSecret` is empty and key `cloudflare.secretKey: "token"`):
     ```sh
     kubectl -n cloudflared create secret generic tunnel-token \
       --from-literal=token="<YOUR_CLOUDFLARE_TUNNEL_TOKEN>"
     ```
   > If your existing `tunnel-token` Secret uses a different data key, override it at install time with `--set cloudflare.secretKey=<YOUR_KEY>`.
4. **Traefik Gateway Service**:
   - Note the internal Kubernetes Service DNS name and port for your Traefik Gateway (for `lab-traefik-kube-gateway`, this is `gateway-traefik.gateway.svc.cluster.local:80`, which forwards to Traefik's `web` listener on container port `8000`).

### Installing from the Local Chart

Because [`deploy/helm/values.yaml`](../deploy/helm/values.yaml) defaults to referencing `"tunnel-token"` (`secret.create: false`, `secret.existingSecret: ""`), you can install directly into the `cloudflared` namespace:

```sh
helm install cloudflare-tunnel ./deploy/helm \
  --namespace cloudflared
```

If you need to specify a different Secret name or key:

```sh
helm install cloudflare-tunnel ./deploy/helm \
  --namespace cloudflared \
  --set secret.existingSecret=tunnel-token \
  --set cloudflare.secretKey=token
```

### Installing from GHCR (OCI)

```sh
helm install cloudflare-tunnel oci://ghcr.io/joeckr/charts/cloudflare-tunnel \
  --namespace cloudflared
```

### Routing Traffic to Traefik Gateway

In the Cloudflare Zero Trust Dashboard under your tunnel's **Public Hostname** tab:

1. **Public Hostname**: Add your domain or subdomain (e.g., `app.example.com` or `*.example.com`).
2. **Service Type**: `HTTP` (or `HTTPS` if terminating TLS at Traefik).
3. **URL**: Point to Traefik's internal cluster Service, e.g.:
   ```text
   gateway-traefik.gateway.svc.cluster.local:80
   ```

> [!TIP]
> **HTTPS Redirects & Client IPs:**
> - Because Cloudflare terminates TLS at the edge, forwarding `HTTP` to Traefik's `web` Service port (`:80` -> container port `:8000`) works without Origin certificates. Ensure Traefik does not force an HTTP-to-HTTPS redirect on that entrypoint, or forward `HTTPS` with **No TLS Verify** enabled.
> - Cloudflare sends the original client IP in `CF-Connecting-IP` and `X-Forwarded-For`. To preserve `X-Forwarded-For` in Traefik, configure Traefik's entrypoint `forwardedHeaders.trustedIPs` to trust your cluster's Pod CIDR.

### Helm Chart Values

| Key | Default | Description |
|---|---|---|
| `secret.create` | `false` | Create an inline Secret from `secret.data` (leave `false` when using ESO / pre-created Secrets) |
| `secret.existingSecret` | `""` | Existing Kubernetes Secret name containing the tunnel token (defaults to `"tunnel-token"` when empty) |
| `secret.data` | `{}` | Key/value map rendered into `Secret.stringData` when `secret.create` is `true` and `secret.existingSecret` is empty (expects key `token`) |
| `cloudflare.secretKey` | `"token"` | Key inside the Secret containing the tunnel token |
| `image.repository` | `"dhi.io/cloudflared"` | Container image repository |
| `image.tag` | `"latest"` | Container image tag |
| `image.pullPolicy` | `"IfNotPresent"` | Image pull policy |
| `replicaCount` | `1` | Number of `cloudflared` replicas |
| `serviceAccount.create` | `true` | Create a dedicated ServiceAccount |
| `serviceAccount.automount` | `false` | Mount Kubernetes API token into the pod |
| `metrics.port` | `2000` | Port for `/ready` liveness probe and Prometheus metrics |
| `podSecurityContext` | `runAsNonRoot: true`, `runAsUser: 65532`, `RuntimeDefault` | Pod-level security context |
| `securityContext` | `allowPrivilegeEscalation: false`, `readOnlyRootFilesystem: true`, drop `ALL` | Container-level security context |
| `resources` | `requests: 50m/64Mi`, `limits: 250m/256Mi` | CPU and memory requests/limits |
| `tolerations` | `control-plane` & `master` `NoSchedule` | Allows scheduling on single-node / control-plane lab nodes |

---

## 3. Proxmox VE LXC via OpenTofu + Ansible + Quadlet `.kube`

> [!WARNING]
> **Proxmox LXC & OCI Deployments May Be Untested:**
> - **Proxmox LXC (`deploy/tofu/proxmox/quadlets/`)** renders `deploy/helm/` into a Podman Quadlet `.kube` unit inside an LXC. If changes are made to the Helm chart or if the chart is not designed specifically for Podman Quadlets, it may not work out of the box and may require some tweaking or corrections.
> - **Proxmox Native OCI (`deploy/tofu/proxmox/oci/`)** relies on native OCI-to-LXC support newly released in Proxmox VE 9.1+. It is experimental, may be untested, and is not guaranteed to work — it is included for experimentation.

Rather than maintaining a duplicate container definition, [`deploy/tofu/proxmox/quadlets/ansible/playbook.yml`](../deploy/tofu/proxmox/quadlets/ansible/playbook.yml) is bundled inside the OpenTofu module so the module can be published as a self-contained OCI artifact to GHCR (`oci://ghcr.io/joeckr/tofu/proxmox/quadlets/cloudflare-tunnel`).

It renders `helm_chart_ref` (either `oci://ghcr.io/joeckr/charts/cloudflare-tunnel` or `../../../helm` locally) on the control node, maps `app_secrets.token` (or `app_secrets.tunnel_token`) into `secret.create: true` and `secret.data.token` inside a `0600` `/etc/containers/systemd/cloudflare-tunnel.yaml` manifest, and deploys a native **Podman Quadlet `.kube` unit** (`/etc/containers/systemd/cloudflare-tunnel.kube`). Because `cloudflared` is outbound-only, `publish_ports` defaults to `[]` (no `PublishPort=` lines emitted); set `publish_ports = ["2000:2000"]` if you want to expose the `/ready` and Prometheus metrics endpoint on the LXC.

```sh
# 1. Copy example variables and customize
cp deploy/tofu/proxmox/quadlets/terraform.tfvars.example deploy/tofu/proxmox/quadlets/terraform.tfvars

# 2. Export Proxmox API credentials and Cloudflare Tunnel token
export PROXMOX_VE_API_TOKEN="user@pam!token-id=token-secret"
export TF_VAR_app_secrets='{"tunnel_token":"<YOUR_CLOUDFLARE_TUNNEL_TOKEN>"}'

# 3. Initialize, validate, plan, and apply (provisions LXC + runs Ansible)
mise run tofu-init
mise run tofu-validate
mise run tofu-plan
mise run tofu-apply

# 4. Tear down when done
mise run tofu-destroy
```

You can also run the bundled Ansible playbook standalone against any existing Linux host or LXC:

```sh
cp deploy/tofu/proxmox/quadlets/ansible/inventory.example.yml deploy/tofu/proxmox/quadlets/ansible/inventory.yml
mise run ansible-check
mise run ansible-deploy
```

---

## 4. Proxmox VE 9.1+ Native OCI-to-LXC (`deploy/tofu/proxmox/oci/` — Experimental)

[`deploy/tofu/proxmox/oci/`](../deploy/tofu/proxmox/oci/) (published to `oci://ghcr.io/joeckr/tofu/proxmox/oci/cloudflare-tunnel`) pulls `docker.io/dhi.io/cloudflared:2026.12.2-debian13` directly as an unprivileged Proxmox VE 9.1+ OCI LXC container without Ansible or Podman. See [`deploy/tofu/proxmox/oci/README.md`](../deploy/tofu/proxmox/oci/README.md) for usage and `TUNNEL_TOKEN` notes.

See [`docs/gitops.md`](gitops.md) for running both Helm and OpenTofu/Ansible under Flux CD with External Secrets Operator.
