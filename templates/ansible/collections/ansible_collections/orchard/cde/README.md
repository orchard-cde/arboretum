# Orchard CDE — Ansible Deployment

Deploy [Orchard](https://github.com/orchard-cde/orchard) using Ansible.

## Prerequisites

- Ansible 8+ (community.general collection)
- A target host running Ubuntu 22.04+ / Debian 12+
- Root or sudo access on the target

## Quick start (single host)

```sh
cd templates/ansible
ansible-playbook collections/ansible_collections/orchard/cde/playbooks/site.yml
```

## Variables

| Variable | Default | Description |
|---|---|---|
| `trellis_version` | `v0.1.0` | Orchard release tag for Trellis |
| `trellis_port` | `8080` | Trellis server port |
| `canopy_version` | `v0.1.0` | Orchard release tag for Canopy |
| `canopy_port` | `3000` | Canopy UI port |
| `canopy_api_url` | `http://127.0.0.1:8080` | Trellis API base URL |
| `orchard_user` | `orchard` | System user for Orchard processes |
| `orchard_home` | `/opt/orchard` | Installation directory |

Override any variable with `--extra-vars`:

```sh
ansible-playbook ... --extra-vars "trellis_port=9090 trellis_version=v0.2.0"
```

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

## Secrets

Set database passwords and other sensitive vars via:

- `--extra-vars` (ad-hoc)
- Ansible Vault (`ansible-vault encrypt`)
- Environment variables in the systemd env files

Never commit secrets to the repository.
