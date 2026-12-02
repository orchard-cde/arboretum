# Orchard CDE — Ansible Deployment

Deploy [Orchard](https://github.com/orchard-cde/orchard) using Ansible.

## Prerequisites

- Ansible 8+ (community.general + community.postgresql collections). Run `ansible-galaxy collection install -r requirements.yml` first: `community.postgresql>=4.0.0` is newer than the version bundled with some Ansible packages
- A target host running Ubuntu 22.04+ / Debian 12+
- Root or sudo access on the target
- Root or sudo access on the target
- PostgreSQL is installed and configured automatically by the `postgres` role

On macOS (Apple Silicon, personal dev box) see
[`guides/ansible-macos-local.md`](../../../../../../guides/ansible-macos-local.md).
On WSL2, systemd must be enabled (`[boot] systemd=true` in `/etc/wsl.conf`).

## Quick start (single host)

```sh
cd templates/ansible
ansible-playbook collections/ansible_collections/orchard/cde/playbooks/site.yml
```

## Variables

| Variable | Default | Description |
|---|---|---|---|
| `trellis_version` | `v0.7.0` | Orchard release tag for Trellis |
| `trellis_port` | `8080` | Trellis server port |
| `trellis_db_url` | `jdbc:postgresql://localhost:5432/orchard` | Trellis database JDBC URL |
| `trellis_db_user` | `orchard` | Trellis database user |
| `trellis_db_password` | `CHANGEME` | Trellis database password |
| `canopy_version` | `v0.5.0` | orchard-ui release tag for Canopy |
| `canopy_port` | `3000` | Canopy UI port |
| `canopy_core_base_url` | `http://127.0.0.1:8080` | Trellis core origin the Canopy BFF proxies `/api` to (origin only, no `/api` suffix) |
| `fence_version` | `v0.7.0` | Orchard release tag for Fence (same release train as Trellis; bump together) |
| `gateway_version` | `v0.7.0` | Orchard release tag for Gateway (same release train as Trellis; bump together) |
| `fence_port` | `7779` | Fence authorization server port |
| `fence_issuer` | `http://localhost/auth` | Public OIDC issuer URL (must match the proxy's `/auth/` prefix) |
| `fence_client_id` | `orchard-ui` | OAuth2 client ID Canopy uses against Fence |
| `fence_client_secret` | `CHANGEME` | OAuth2 client secret for the `fence_client_id` client |
| `fence_redirect_uri` | `http://localhost:3000/callback` | OAuth2 redirect URI registered for the Canopy client |
| `fence_google_client_id` / `fence_google_client_secret` | `""` | Upstream Google OAuth2 credentials Fence uses to authenticate users. Left empty, Fence runs in standalone mode (see below) instead of failing to start |
| `postgres_db_name` | `orchard` | PostgreSQL database name |
| `postgres_db_user` | `orchard` | PostgreSQL user name |
| `postgres_db_password` | `CHANGEME` | PostgreSQL user password |
| `orchard_user` | `orchard` | System user for Orchard processes |
| `orchard_home` | `/opt/orchard` | Installation directory |
| `proxy_backends` | see below | List of `{name, path, upstream}` backend services fronted by the proxy |
| `proxy_tls_cert` / `proxy_tls_key` | `""` | Optional TLS cert/key paths for the proxy |
| `orchard_group` | `orchard` (Linux) / login user's primary gid (macOS) | Group owning Orchard files |
| `orchard_java_bin` | `""` → `java_home -v 25`, then `$JAVA_HOME` (macOS) | Java binary for Fence, Gateway, and jar-mode Trellis on macOS |
| `orchard_preflight` | `true` | macOS: verify JDK, PostgreSQL, nginx, QEMU before deploying |
| `orchard_nginx_bin` | `""` → Homebrew nginx (macOS) | nginx binary for the macOS proxy agent |
| `qemu_bin_dir` | `/opt/homebrew/bin` | macOS: where QEMU binaries are checked |
| `postgres_login_user` / `_host` / `_unix_socket` / `_port` | login user / `""` / `""` / `5432` | macOS: how the playbook connects to your PostgreSQL |
| `orchard_artifact_source` | `release` | `release` downloads from GitHub; `local` copies from `local_artifacts_dir` instead |
| `local_artifacts_dir` | `""` | Directory holding locally built artifacts; required when `orchard_artifact_source=local` |

**Fence standalone mode:** if `fence_google_client_id` or `fence_google_client_secret`
is empty, the `fence` role sets `SPRING_PROFILES_ACTIVE=standalone`, which activates
Fence's `standalone` Spring profile — it authenticates every request as a fixed
`dev@localhost` principal instead of requiring a real upstream Google OAuth2 login.
This is inferred from absent credentials specifically for this collection's dev/test
deployments — it is a deliberate trade-off, not a hardened default: a real deployment
that forgets to set Google credentials will silently come up in standalone mode
rather than failing loudly. Set both `fence_google_client_id` and
`fence_google_client_secret` to disable it.

Override any variable with `--extra-vars`:

```sh
ansible-playbook ... --extra-vars "trellis_port=9090 trellis_version=v0.7.0"
```

## Reverse proxy

A dedicated `proxy` role (nginx) provides a single public origin. It forwards
`/api/` to Trellis and (when `proxy_serve_ui` is true) `/` to Canopy, so both
the API and the UI answer on one address. The `/api/` prefix is **preserved**
when forwarding — Trellis serves its controllers under `/api`, so the proxy
must not strip it.

Canopy (`orchard-ui-backend`) is itself a BFF that can proxy `/api` to Trellis
via `canopy_core_base_url`; in the single-host nginx layout the browser reaches
Trellis through nginx directly, and `canopy_core_base_url` gives Canopy the
Trellis origin for any direct access.

On single-host deployments the proxy listens on `:80` and forwards to Trellis
(`/api/`) and Canopy (`/`) on the same box. On multi-host deployments, override
`proxy_backends` for the `proxy` group so its `upstream` entries point at the
real backend hosts instead of `127.0.0.1` (see `inventory/multi-host.yml.example`),
and set `canopy_core_base_url` to the Trellis address.

## Building from source (local testing)

By default (`orchard_artifact_source=release`) `trellis`, `canopy`, and
`fence` are installed from published GitHub releases. To test an
unreleased/local build instead, build the three artifacts yourself and
point `local_artifacts_dir` at the directory holding them:

| Role | Expected filename in `local_artifacts_dir` |
|---|---|
| `trellis` | `orchard-server` |
| `canopy` | `orchard-ui-backend` |
| `fence` | `fence.jar` |

Minimal example, building by hand:

```sh
# From the orchard repo
# nativeCompile is slow (~5-10 min on first run, GraalVM ahead-of-time
# compilation) — this is expected, not a hang.
./gradlew :trellis:nativeCompile :fence:bootJar
mkdir -p /path/to/arboretum/build
cp trellis/build/native/nativeCompile/orchard-server /path/to/arboretum/build/
cp fence/build/libs/fence-*.jar /path/to/arboretum/build/fence.jar

# From the orchard-ui repo
./gradlew :backend:nativeCompile
cp backend/build/native/nativeCompile/orchard-ui-backend /path/to/arboretum/build/

# From arboretum
ansible-playbook collections/ansible_collections/orchard/cde/playbooks/site.yml \
  -e orchard_artifact_source=local \
  -e local_artifacts_dir=/path/to/arboretum/build
```

`-e` extra-vars take precedence over each role's own `local_artifacts_dir`
default, so one flag applies to all three roles in the same run.

### External database (e.g. AWS RDS)

To use a managed Postgres instead of the bundled `postgres` role, skip that
role and point Trellis at the external endpoint:

    ansible-playbook collections/ansible_collections/orchard/cde/playbooks/site.yml \
      --skip-tags postgres \
      -e "trellis_db_url=jdbc:postgresql://DB_HOST:5432/orchard" \
      -e "trellis_db_user=orchard" \
      -e "trellis_db_password=SECRET"

### Single public origin (reverse proxy serves the UI)

By default (`proxy_serve_ui: true`) nginx serves the Canopy UI at `/` and proxies
`/api/` to Trellis — a single origin suitable for placing behind a load balancer.
The `/` upstream assumes Canopy runs on the same host as the proxy (the default
single-host layout). For a multi-host layout where the proxy node is separate
from Canopy, set `proxy_serve_ui=false`.

### AWS nursery provider

To have Trellis provision dev-environment VMs (seedlings) on EC2, set
`trellis_nursery_provider=aws` and supply the AWS settings. The role renders
these into `trellis.env` as `ORCHARD_NURSERY_*` env vars and places the SSH key
Trellis uses to reach seedlings:

    ansible-playbook ... \
      -e "trellis_nursery_provider=aws" \
      -e "trellis_aws_nursery_region=us-east-1" \
      -e "trellis_aws_nursery_ami_id=ami-..." \
      -e "trellis_aws_nursery_key_pair_name=orchard-seedling" \
      -e "trellis_aws_nursery_security_group_id=sg-..." \
      -e "trellis_aws_nursery_subnet_id=subnet-..." \
      -e "trellis_aws_nursery_ip_mode=PRIVATE" \
      -e "trellis_aws_nursery_ssh_key_path=/opt/orchard/.ssh/orchard_ed25519" \
      -e "trellis_aws_nursery_ssh_public_key=ssh-ed25519 AAAA..." \
      -e "trellis_aws_nursery_ssh_key_src=/path/to/staged/private_key"

Credentials use the AWS SDK default chain (an instance role works). The default
`trellis_nursery_provider=qemu` leaves this off. The OpenTofu `aws-single-host`
template wires all of this automatically.

## Multi-host deployment

1. Copy `inventory/multi-host.yml.example` to `inventory/multi-host.yml`
2. Edit host addresses and groups
3. Run:

```sh
ansible-playbook -i inventory/multi-host.yml collections/ansible_collections/orchard/cde/playbooks/site.yml
```

## Per-component playbooks

Deploy only Trellis:

```sh
ansible-playbook collections/ansible_collections/orchard/cde/playbooks/trellis.yml
```

Deploy only Canopy:

```sh
ansible-playbook collections/ansible_collections/orchard/cde/playbooks/canopy.yml
```

Deploy only the proxy:

```sh
ansible-playbook collections/ansible_collections/orchard/cde/playbooks/proxy.yml
```

## Hardware acceleration

The `qemu` role installs QEMU binaries (`qemu-system-*`, `qemu-img`) and
automatically enables KVM hardware acceleration when the host supports it
(bare metal or a nested-virt-enabled cloud instance).

Detection uses `/dev/kvm` as the single source of truth — no CPU flag
grepping — and works identically on x86_64 and aarch64. When the host doesn't
support KVM (nested virt off, no VT-x/AMD-V, running inside a container), the
role completes silently and `QemuSeedlingProvider` falls back to TCG software
emulation.

> **Known caveat:** On Linux aarch64 hosts, KVM enablement has no observable
> effect until [orchard-cde/orchard#169](https://github.com/orchard-cde/orchard/issues/169)
> is resolved — `QemuSeedlingProvider` currently hardcodes `-accel hvf` on any
> aarch64 binary path, which is macOS-only. The role is correct and inert until
> that fix lands.

## Upgrading

Orchard is pre-1.0 and its database migrations were reset between releases
(most recently between v0.6.0 and v0.7.0). Bumping `trellis_version` on an
existing install and re-running `site.yml` fails Flyway validation against the
old schema. Upgrades from an earlier pin are not supported yet.

To move to a newer release, tear down and reinstall:

```sh
ansible-playbook collections/ansible_collections/orchard/cde/playbooks/cleanup.yml
ansible-playbook collections/ansible_collections/orchard/cde/playbooks/site.yml
```

No grove or user data carries over. Back up anything you need first.

## Testing

The molecule scenario (`molecule/default`) converges the `common`, `qemu`, and
`fence` roles on `geerlingguy/docker-ubuntu2404-ansible` (a minimized Ubuntu
24.04 with systemd) and then runs `verify.yml`. CI runs it on every template
change. Molecule installs the collection and its dependencies itself, so
locally it is one command from this directory:

```sh
uv tool run --from molecule --with ansible-core --with 'molecule-plugins[docker]' molecule test
```

On macOS with podman instead of Docker, point the driver at the podman machine
socket first:

```sh
export DOCKER_HOST=unix://$(podman machine inspect --format '{{.ConnectionInfo.PodmanSocket.Path}}')
```

## Secrets

Set database passwords and other sensitive vars via:

- `--extra-vars` (ad-hoc)
- Ansible Vault (`ansible-vault encrypt`)
- Environment variables in the systemd env files

Never commit secrets to the repository.

This applies to `fence_client_secret`, `fence_google_client_id`, and
`fence_google_client_secret` the same way it already applies to
`trellis_db_password` and `postgres_db_password` — these default to
placeholders and must be overridden per-inventory via one of the methods
above, never committed as plain values.
