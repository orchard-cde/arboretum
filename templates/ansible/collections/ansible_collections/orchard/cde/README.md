# Orchard CDE — Ansible Deployment

Deploy [Orchard](https://github.com/orchard-cde/orchard) using Ansible.

## Prerequisites

- Ansible 8+ (community.general + community.postgresql collections)
- A target host running Ubuntu 22.04+ / Debian 12+
- Root or sudo access on the target
- Root or sudo access on the target
- PostgreSQL is installed and configured automatically by the `postgres` role

## Quick start (single host)

```sh
cd templates/ansible
ansible-playbook collections/ansible_collections/orchard/cde/playbooks/site.yml
```

## Variables

| Variable | Default | Description |
|---|---|---|---|
| `trellis_version` | `v0.2.0` | Orchard release tag for Trellis |
| `trellis_port` | `8080` | Trellis server port |
| `trellis_db_url` | `jdbc:postgresql://localhost:5432/orchard` | Trellis database JDBC URL |
| `trellis_db_user` | `orchard` | Trellis database user |
| `trellis_db_password` | `CHANGEME` | Trellis database password |
| `canopy_version` | `v0.2.0` | Orchard release tag for Canopy |
| `canopy_port` | `3000` | Canopy UI port |
| `canopy_api_url` | `http://127.0.0.1/api` | API base URL Canopy calls (routed through the proxy) |
| `postgres_db_name` | `orchard` | PostgreSQL database name |
| `postgres_db_user` | `orchard` | PostgreSQL user name |
| `postgres_db_password` | `CHANGEME` | PostgreSQL user password |
| `orchard_user` | `orchard` | System user for Orchard processes |
| `orchard_home` | `/opt/orchard` | Installation directory |
| `proxy_backends` | see below | List of `{name, path, upstream}` backend services fronted by the proxy |
| `proxy_tls_cert` / `proxy_tls_key` | `""` | Optional TLS cert/key paths for the proxy |

Override any variable with `--extra-vars`:

```sh
ansible-playbook ... --extra-vars "trellis_port=9090 trellis_version=v0.2.0"
```

## Reverse proxy

A dedicated `proxy` role (nginx) always sits in front of backend services —
today that's Trellis, and any future service (e.g. `auth`) joins the same
gateway. Canopy is the one exception: it's the UI's direct entry point, so it
is not proxied. This keeps a single, stable address for the API layer
regardless of topology — Canopy's `canopy_api_url` talks to the proxy, not
straight to Trellis, so it's just another API consumer like any external
client.

On single-host deployments this is transparent: the proxy listens on
`127.0.0.1:80` and forwards `/api/` to Trellis on the same box. On multi-host
deployments, override `proxy_backends` for the `proxy` group so its
`upstream` entries point at the real backend hosts instead of `127.0.0.1`
(see `inventory/multi-host.yml.example`), and point `canopy_api_url` at the
proxy node's address.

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

## Secrets

Set database passwords and other sensitive vars via:

- `--extra-vars` (ad-hoc)
- Ansible Vault (`ansible-vault encrypt`)
- Environment variables in the systemd env files

Never commit secrets to the repository.
