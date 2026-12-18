# GitOps with Flux CD, `tofu-controller`, and External Secrets

`lab-cloudflare-tunnel` is designed so **Flux CD** acts as the single GitOps operator for both deployment targets:

- **Kubernetes (`deploy/helm/`)** — Reconciled via Flux `HelmRelease`.
- **Proxmox VE LXC (`deploy/tofu/proxmox/quadlets/` with bundled `ansible/` rendering `helm_chart_ref` to a Quadlet `.kube` unit)** — Published as an OCI module artifact to GHCR (`oci://ghcr.io/joeckr/tofu/proxmox/quadlets/cloudflare-tunnel`) and reconciled via Flux [`tofu-controller`](https://github.com/flux-iac/tofu-controller) using an Ansible + Helm `tf-runner` image (an experimental Proxmox VE 9.1+ native OCI module is also published at `oci://ghcr.io/joeckr/tofu/proxmox/oci/cloudflare-tunnel`).
- **Secrets (Both Targets)** — Synced from your secret store into Kubernetes `Secret` objects by **External Secrets Operator (ESO)** and injected into Helm and OpenTofu/Ansible without committing credentials to Git.

```text
Git Repo (main) — Single Source of Truth: deploy/helm/
  ├── deploy/helm/       ──> Flux HelmRelease ──> K8s Pod (reads TUNNEL_TOKEN from ESO Secret `tunnel-token`)
  └── deploy/tofu/       ──> Flux tofu-controller (Ansible + Helm runner)
        ├── bpg/proxmox  ──> Provisions/updates Proxmox LXC (1 vCPU, 512 MiB RAM, 8 GiB disk)
        └── ansible      ──> Renders deploy/helm/ (0600 YAML w/ token Secret) + .kube Quadlet + restarts systemd
                               ▲
External Secret Store ──> ESO ─┴─> K8s Secrets (Proxmox token, SSH key, app_secrets)
```

---

## 1. Syncing Secrets with External Secrets Operator (ESO)

Create `ExternalSecret` resources in your Flux cluster repo to materialize Kubernetes `Secret` objects:

1. **Proxmox API token** (`proxmox-credentials`) — contains key `proxmox_api_token` (or `PROXMOX_VE_API_TOKEN`).
2. **SSH private key** (`cloudflare-tunnel-ssh-key`) — contains key `id_ed25519` (mounted as a file into the `tofu-controller` runner pod).
3. **Kubernetes Secret for Helm** (`tunnel-token` in namespace `cloudflared`) — contains key `token`, referenced directly by `secret.existingSecret: tunnel-token` with `secret.create: false`.
4. **Proxmox LXC `app_secrets`** (`cloudflare-tunnel-tofu-secrets`) — JSON-encoded map containing `token` (or `tunnel_token`) passed to OpenTofu so Ansible renders it into `secret.create: true` / `secret.data.token` inside `/etc/containers/systemd/cloudflare-tunnel.yaml` (`0600`, `no_log: true`).

Example `ExternalSecret` for `app_secrets` (JSON map for `tofu-controller` `varsFrom`):

```yaml
apiVersion: external-secrets.io/v1beta1
kind: ExternalSecret
metadata:
  name: cloudflare-tunnel-tofu-secrets
  namespace: flux-system
spec:
  refreshInterval: 1h
  secretStoreRef:
    name: cluster-secret-store
    kind: ClusterSecretStore
  target:
    name: cloudflare-tunnel-tofu-secrets
    template:
      data:
        # Maps directly to OpenTofu `variable "app_secrets"` (map(string)) via varsFrom
        app_secrets: |
          {{ dict "tunnel_token" .tunnel_token | toJson }}
  data:
    - secretKey: tunnel_token
      remoteRef:
        key: cloudflare-tunnel/config
        property: token
```

---

## 2. Reconciling Proxmox LXC + Quadlet via Flux `tofu-controller`

Point a Flux `Terraform` custom resource at `./deploy/tofu/proxmox/quadlets` using an Ansible-enabled `tf-runner` image:

```yaml
apiVersion: infra.contrib.fluxcd.io/v1alpha2
kind: Terraform
metadata:
  name: cloudflare-tunnel-quadlets
  namespace: flux-system
spec:
  interval: 15m
  approvePlan: auto
  path: ./deploy/tofu/proxmox/quadlets
  sourceRef:
    kind: GitRepository
    name: lab-cloudflare-tunnel
    namespace: flux-system

  # Use an Ansible-enabled tf-runner image and mount the ESO-managed SSH private key
  runnerPodTemplate:
    spec:
      image: ghcr.io/<your-org>/tf-runner-ansible:<tag>
      volumes:
        - name: ssh-key
          secret:
            secretName: cloudflare-tunnel-ssh-key
            defaultMode: 0400
      volumeMounts:
        - name: ssh-key
          mountPath: /etc/ssh-key
          readOnly: true

  # Non-sensitive configuration
  vars:
    - name: proxmox_endpoint
      value: "https://pve.example.com:8006/"
    - name: node_name
      value: "pve"
    - name: hostname
      value: "cloudflare-tunnel"
    - name: template_file_id
      value: "local:vztmpl/debian-13-standard_13.1-2_amd64.tar.zst"
    - name: ipv4_address
      value: "192.168.1.51/24"
    - name: ipv4_gateway
      value: "192.168.1.1"
    - name: ssh_public_keys
      value:
        - "ssh-ed25519 AAAA... flux-tofu-runner"
    - name: enable_ansible
      value: true
    - name: helm_chart_ref
      value: "oci://ghcr.io/joeckr/charts/cloudflare-tunnel"
    - name: helm_chart_version
      value: "0.3.0"
    - name: ansible_ssh_private_key_file
      value: "/etc/ssh-key/id_ed25519"

  # Sensitive inputs injected from ESO-managed Kubernetes Secrets
  varsFrom:
    - kind: Secret
      name: proxmox-credentials             # supplies `proxmox_api_token`
    - kind: Secret
      name: cloudflare-tunnel-tofu-secrets  # supplies `app_secrets`
```

### How Updates Flow Automatically

1. **Chart version or bundled playbook change**:
   - `main.tf` computes `deploy_config_hash` over `ansible/playbook.yml`, `hostname`, `helm_chart_ref`, `helm_chart_version`, and `publish_ports` and passes it to `ansible_playbook`.
   - When you bump `helm_chart_version` (or update the bundled playbook), Flux `tofu-controller` detects the hash change, runs `ansible-playbook`, re-renders the Helm chart into `/etc/containers/systemd/cloudflare-tunnel.yaml`, updates `cloudflare-tunnel.kube`, and reloads/restarts `cloudflare-tunnel`.
2. **Token rotation in ESO**:
   - ESO updates the Kubernetes `Secret` → `varsFrom` passes the updated `app_secrets` map → OpenTofu re-runs `ansible_playbook` → Ansible re-renders `/etc/containers/systemd/cloudflare-tunnel.yaml` (`0600`, `no_log: true`) with the rotated tunnel token and restarts `cloudflare-tunnel`.
3. **Container image updates**:
   - Handled automatically on the LXC by `podman-auto-update.timer` (enabled by Ansible) with automatic rollback if the healthcheck fails.

---

## 3. Reconciling Kubernetes via Flux `HelmRelease`

For Kubernetes clusters, point a Flux `HelmRelease` at the published OCI chart from GHCR (`oci://ghcr.io/joeckr/charts/cloudflare-tunnel`) and reference your ESO-managed `tunnel-token` `Secret`:

```yaml
apiVersion: helm.toolkit.fluxcd.io/v2
kind: HelmRelease
metadata:
  name: cloudflare-tunnel
  namespace: cloudflared
spec:
  interval: 15m
  chartRef:
    kind: OCIRepository
    name: cloudflare-tunnel
    namespace: flux-system
  values:
    secret:
      create: false
      existingSecret: tunnel-token
    cloudflare:
      secretKey: token
```
