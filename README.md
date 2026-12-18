# lab-cloudflare-tunnel

A reusable, hardened **remotely managed Cloudflare Tunnel (`cloudflared`)** deployment repository — supporting local Podman Compose testing, Kubernetes enforcing `restricted` Pod Security Standards (routing external traffic into an in-cluster **Traefik Kubernetes Gateway**), and **Proxmox VE LXC** via OpenTofu + Ansible rendering the Helm chart to a Podman Quadlet `.kube` unit.

---

## Architecture

```text
Internet ──> Cloudflare Edge ──(Tunnel)──> cloudflared Pod ──> Traefik Gateway Service ──(HTTPRoute)──> App Pods
```

- **Remotely Managed Tunnel**: Routing rules and public hostnames are managed in the **Cloudflare Zero Trust Dashboard** rather than local ConfigMaps. `cloudflared` reads its `TUNNEL_TOKEN` directly from a Kubernetes `Secret`.
- **Traefik Gateway Integration**: Point Cloudflare Tunnel public hostnames at your Traefik Gateway's internal ClusterIP Service (e.g., `http://gateway-traefik.gateway.svc.cluster.local:80`). `cloudflared` preserves the `Host` header so Traefik `Gateway` and `HTTPRoute` resources route requests to your backend services as usual.
- **No Custom Image Required**: The upstream `dhi.io/cloudflared` image is built on `distroless/nonroot` (`USER 65532:65532`), requires no filesystem writes in remote token mode, and binds only unprivileged port `2000` for `/ready` metrics.

## Features

- **Multi-Target Deployments (`deploy/`)**:
  - **Helm Chart (`deploy/helm/`)**: Single source of truth for `cloudflared` — PSS `restricted` defaults (`runAsNonRoot: true`, `runAsUser: 65532`, `readOnlyRootFilesystem: true`, `capabilities.drop: ["ALL"]`, `automountServiceAccountToken: false`) referencing a pre-existing `tunnel-token` Secret by default (or optional `secret.create: true` with `secret.data.token`).
  - **OpenTofu (`deploy/tofu/{env}/{target}/`)**: Self-contained, OCI-publishable modules:
    - `deploy/tofu/proxmox/quadlets/` — Unprivileged Proxmox VE LXC (`bpg/proxmox` + bundled `ansible/` rendering `helm_chart_ref` into an outbound-only Podman Quadlet `.kube` unit).
    - `deploy/tofu/proxmox/oci/` — Experimental Proxmox VE 9.1+ native OCI-to-LXC (`proxmox_oci_image`, no Ansible/Podman).
    - *Note: Proxmox LXC and OCI deployments may be untested. LXC renders `deploy/helm/` into Podman Quadlets and may require tweaking if chart changes are not Quadlet-compatible; Proxmox VE 9.1+ native OCI-to-LXC is experimental and not guaranteed to work.*
- **Local Compose (`compose.yml`)**:
  - Test your Cloudflare Tunnel token locally with Podman Compose in seconds.
- **Structured Documentation (`docs/`)**:
  - Dedicated documentation directory for deployment guides, GitOps, security standards, and testing workflows.
- **Environment & Tooling (`mise` & `hk`)**:
  - `mise.toml`: Tool version management (`helm`, `opentofu`, `tflint`, `terraform-docs`, `ansible-lint`, `betterleaks`, `addlicense`, `trivy`, `actionlint`, `shellcheck`, `zizmor`, `hk`, `pkl`, `tombi`, `yamllint`) and task aliases.
  - `hk.pkl`: Git hooks and checks enforcing Conventional Commits, branch protection, secret scanning (`betterleaks`), Helm linting, OpenTofu formatting/linting/docs (`tofu fmt`, `tflint`, `terraform-docs`), Ansible linting (`ansible-lint`), IaC misconfiguration scanning (`trivy config`), workflow linting (`actionlint`), security audits (`zizmor`), YAML/TOML linting, shell checking (`shellcheck`), and license checks.
- **GitHub Actions CI (`.github/workflows/`)**:
  - Reusable workflows powered by [`joeckr/ci-templates`](https://github.com/joeckr/ci-templates) (`v1.26.0`): `lint.yml`, `security.yml`, `release.yml` (publishes `oci://ghcr.io/joeckr/charts/cloudflare-tunnel`, `oci://ghcr.io/joeckr/tofu/proxmox/quadlets/cloudflare-tunnel`, and `oci://ghcr.io/joeckr/tofu/proxmox/oci/cloudflare-tunnel`), and `test_release.yml`.

---

## Documentation

Extended guides live under [`docs/`](docs/README.md):

- [Deployment Methods](docs/deployment.md) — Local Compose, Kubernetes via Helm (`tunnel-token` Secret, Traefik Gateway routing, chart values), and Proxmox LXC via OpenTofu + Ansible.
- [GitOps (Flux CD & External Secrets)](docs/gitops.md) — Reconciling Helm and Proxmox LXC (`tofu-controller` + Ansible runner) with Flux CD and ESO secret injection.
- [Security & Hardened Architecture](docs/security.md) — Kubernetes PSS `restricted` compliance matrix, Proxmox LXC defaults, and hardened Podman setup.
- [Testing & Validation](docs/testing.md) — 3-tier container/Kubernetes validation workflow (`/ready` verification) and OpenTofu validation.

---

## Directory Structure

```text
.
├── .github/
│   ├── dependabot.yml
│   └── workflows/
│       ├── lint.yml                     # actionlint, ansible-lint, commitlint, opentofu-docs/lint, shellcheck
│       ├── security.yml                 # betterleaks, trivy-config, zizmor
│       ├── release.yml                  # Semantic release + Helm & OpenTofu OCI publishing to GHCR
│       └── test_release.yml             # PR dry-run test for releases, Helm, and OpenTofu packaging
├── deploy/
│   ├── helm/
│   │   ├── Chart.yaml                   # Helm chart definition (single source of truth)
│   │   ├── values.yaml                  # Default configuration values
│   │   ├── .helmignore                  # Ignore rules for chart packaging
│   │   └── templates/                   # Hardened cloudflared Deployment, ServiceAccount, optional Secret
│   └── tofu/
│       └── proxmox/
│           ├── quadlets/                     # Self-contained OCI-publishable Proxmox LXC module + bundled Ansible
│           │   └── ansible/             # Renders Helm chart to an outbound-only Podman Quadlet .kube unit
│           └── oci/                     # Experimental Proxmox VE 9.1+ native OCI-to-LXC module
├── docs/
│   ├── README.md                        # Documentation index
│   ├── deployment.md                    # Multi-target deployment & Traefik routing guide
│   ├── gitops.md                        # Flux CD, tofu-controller, and External Secrets guide
│   ├── security.md                      # Hardened container, Podman, and LXC security
│   └── testing.md                       # Validation and testing tiers
├── compose.yml                          # Local Podman Compose definition
├── hk.pkl                               # hk git hooks and checks configuration
├── mise.toml                            # Mise tools and tasks
└── README.md
```

---

## Quick Start & Tasks

### Setup

```bash
# Install tools and git hooks
mise run install
```

### Available Tasks

Run tasks with `mise run <task>`:

| Task | Description | Command |
|---|---|---|
| `install` | Install tools, set up git hooks, and apply GitHub repo settings | `hk install --mise` (depends on `repo-settings`) |
| `repo-settings` | Enable delete-branch-on-merge, security alerts, and branch ruleset via `gh` | `gh repo edit ...` |
| `hk` (or `check`) | Run all linters and hook checks | `hk check --all` |
| `compose` | Start local `cloudflared` container with Podman Compose | `podman compose up -d` |
| `down` | Stop local Podman Compose stack | `podman compose down` |
| `logs` | View Podman Compose logs | `podman compose logs -f` |
| `play` | Test Helm chart manifests locally with Podman Play Kube | `podman play kube rendered.yaml --publish-all` |
| `play-d` | Stop and remove Podman Play Kube pods | `podman play kube rendered.yaml --down` |
| `helm-d` | Build Helm chart dependencies | `helm dependency build deploy/helm/` |
| `helm-l` | Lint Helm chart | `helm lint deploy/helm/` |
| `helm-t` | Render Helm chart templates to `rendered.yaml` | `helm template test deploy/helm/ > rendered.yaml` |
| `helm-i` | Install Helm chart to current Kubernetes cluster | `helm install test deploy/helm/` |
| `helm-u` | Uninstall Helm chart release from cluster | `helm uninstall test` |
| `tofu-init [target]` | Initialize OpenTofu for a target (default: `proxmox/quadlets`) | `tofu -chdir=deploy/tofu/<target> init` |
| `tofu-fmt` | Format all OpenTofu files under `deploy/tofu/` | `tofu fmt -recursive deploy/tofu` |
| `tofu-validate [target]` | Validate OpenTofu config (target or all targets) | `tofu -chdir=deploy/tofu/<target> validate` |
| `tofu-plan [target]` | Plan OpenTofu changes (default: `proxmox/quadlets`) | `tofu -chdir=deploy/tofu/<target> plan` |
| `tofu-apply [target]` | Apply OpenTofu config (default: `proxmox/quadlets`) | `tofu -chdir=deploy/tofu/<target> apply` |
| `tofu-destroy [target]` | Destroy OpenTofu resources (default: `proxmox/quadlets`) | `tofu -chdir=deploy/tofu/<target> destroy` |
| `tofu-test [target]` | One-command test deploy using `terraform.tfvars` & `~/.ssh/proxmox_lab` | `tofu init && tofu apply` (default: `proxmox/quadlets`) |
| `tofu-test-d [target]` | Destroy test deployment for a target | `tofu destroy` (default: `proxmox/quadlets`) |
| `tofu-docs [target]` | Regenerate OpenTofu README docs (target or all targets) | `terraform-docs markdown table ...` |
| `ansible-check [target]` | Dry-run bundled Ansible playbook (default: `proxmox/quadlets`) | `ansible-playbook --check --diff ...` |
| `ansible-deploy [target]` | Deploy Quadlet units with bundled Ansible (default: `proxmox/quadlets`) | `ansible-playbook ...` |
| `trivy-config` | Scan `deploy/` for IaC misconfigurations | `trivy config --severity CRITICAL,HIGH --exit-code 1 deploy` |
| `trivy-fs` | Scan repository filesystem for security vulnerabilities | `trivy fs .` |

---

## Conventional Commits & Releases

Commits must follow the [Conventional Commits](https://www.conventionalcommits.org/) specification:
- `feat: add new feature` -> Triggers a **minor** release (e.g., `v0.2.0` -> `v0.3.0`).
- `fix: resolve issue` -> Triggers a **patch** release (e.g., `v0.2.0` -> `v0.2.1`).
- `feat!: breaking change` -> Triggers a **major** release.
- `chore:`, `docs:`, `ci:`, `test:`, `refactor:` -> Maintenance changes (no release bump).

Upon merging to `main`, the `release.yml` workflow automatically computes the next version, updates `version` and `appVersion` in `deploy/helm/Chart.yaml`, creates a Git tag, publishes a GitHub Release, and packages and pushes the Helm chart and the Proxmox (`proxmox/quadlets` and `proxmox/oci`) OpenTofu modules to GHCR.

## Support

If you find this project useful, consider supporting my work on [Ko-fi](https://ko-fi.com/joeckr):

[![ko-fi](https://ko-fi.com/img/githubbutton_sm.svg)](https://ko-fi.com/joeckr)

## License

Please refer to the `LICENSE` file for details.
