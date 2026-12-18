# Security & Hardened Architecture

`lab-cloudflare-tunnel` is configured to pass Kubernetes **Pod Security Admission (PSA)** `restricted` enforcement out of the box and follows least-privilege defaults on Proxmox VE LXC.

---

## Hardened Container Standards (Kubernetes PSS `restricted`)

The upstream `dhi.io/cloudflared` image is built on `distroless/nonroot` (`USER 65532:65532`), requires no filesystem writes in remote token mode, and makes outbound-only connections to the Cloudflare edge (exposing only unprivileged port `2000` for `/ready` and Prometheus metrics).

### Compliance Matrix

| Security Dimension | Restricted Standard Requirement | Chart Implementation |
|---|---|---|
| **Non-Root User** | `runAsNonRoot: true`, non-zero UID | `runAsNonRoot: true`, `runAsUser: 65532` (matches upstream distroless `nonroot`) |
| **Root Filesystem** | Read-only recommended / supported | `readOnlyRootFilesystem: true` |
| **Capabilities** | Drop `ALL` capabilities | `capabilities.drop: ["ALL"]` |
| **Privilege Escalation** | `allowPrivilegeEscalation: false` | Enforced in container `securityContext` |
| **Seccomp Profile** | `RuntimeDefault` or `Localhost` | `seccompProfile.type: RuntimeDefault` |
| **Service Account Token** | Disabled when Kubernetes API access isn't needed | `automountServiceAccountToken: false` on both Pod and ServiceAccount |
| **Secret Handling** | No plaintext credentials in Helm values | References a pre-existing native Kubernetes `Secret` by default (`secret.create: false`) |
| **Ports** | Unprivileged ports (> 1024) | Outbound-only to Cloudflare edge; metrics/liveness on port `2000` |
| **Control-Plane Scheduling** | Optional lab cluster scheduling | Includes `control-plane` and `master` `NoSchedule` tolerations |

---

## Proxmox LXC Security Defaults

The OpenTofu configurations in [`deploy/tofu/proxmox/quadlets/`](../deploy/tofu/proxmox/quadlets/) (and experimental [`deploy/tofu/proxmox/oci/`](../deploy/tofu/proxmox/oci/)) follow least-privilege defaults:

- **Unprivileged Containers**: `unprivileged = true` by default so container UIDs are mapped to unprivileged host UIDs.
- **No Inbound Ports Published**: `publish_ports` defaults to `[]` so the Quadlet unit emits no `PublishPort=` lines for this outbound-only daemon unless explicitly configured.
- **No Committed Credentials**: Authentication uses `PROXMOX_VE_API_TOKEN` and sensitive `app_secrets` rather than committing tokens to Git.
- **Protected Quadlet Manifests**: Ansible writes the rendered Kubernetes manifest containing the tunnel token Secret to `/etc/containers/systemd/cloudflare-tunnel.yaml` with `0600` permissions and `no_log: true`.

---

## Local Environment & Podman Setup

To ensure containerized applications and Helm charts tested locally run cleanly when deployed to hardened Kubernetes environments, this repository is designed to be used alongside the Podman configuration in [joeckr/dotfiles](https://github.com/joeckr/dotfiles).

The dotfiles repository provides a centralized [`containers.conf`](https://github.com/joeckr/dotfiles/blob/main/containers/containers.conf) (deployed to `~/.config/containers/containers.conf`) that configures Podman to enforce rootless and hardened container runtime restrictions in testing:

| Security Rule | Podman Configuration | Description |
|---|---|---|
| **Random UID (`MustRunAsRange`)** | `userns = "auto"` | Allocates dynamic subordinate UID/GID ranges from `/etc/subuid` and `/etc/subgid`. |
| **Drop Capabilities** | `default_capabilities = ["NET_BIND_SERVICE"]` | Drops standard root capabilities and permits only `NET_BIND_SERVICE`. |
| **Disallow Privileged** | `privileged = false` | Disallows privileged container execution by default. |
| **Seccomp Profile** | `seccomp_profile = "/usr/share/containers/seccomp.json"` | Enforces the runtime default seccomp profile (`RuntimeDefault`). |
| **Namespace Isolation** | `cgroupns`, `ipcns`, `pidns`, `utsns = "private"` | Enforces private container namespaces. |
