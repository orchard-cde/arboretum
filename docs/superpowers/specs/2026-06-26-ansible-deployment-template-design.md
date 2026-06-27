# Ansible Deployment Template — Design Spec

## Problem

Arboretum provides deployment templates for standing up [Orchard CDE](https://github.com/orchard-cde/orchard).
The current template lineup is OpenTofu (MVP), Helm/Kubernetes (next), and shell
bootstrap (planned). Users who manage infrastructure with Ansible need a native
template — Ansible playbooks that deploy and configure the full Orchard stack.

## Template structure within Arboretum

The Ansible template lives at `templates/ansible/` at the repo root, matching the
planned layout described in `README.md`:

```
templates/ansible/
├── requirements.yml
├── ansible.cfg
├── inventory/
│   ├── single-host.yml          # Default: all-in-one deployment
│   └── multi-host.yml.example   # Template for splitting across hosts
└── collections/
    └── ansible_collections/
        └── orchard/
            └── cde/
                ├── galaxy.yml    # Collection metadata (namespace: orchard.cde)
                ├── README.md     # Deploy guide — the "guide" for this template
                ├── roles/
                │   ├── common/   # OS prereqs, Docker/Java, base configuration
                │   ├── trellis/  # Trellis Spring Boot server
                │   └── canopy/   # Orchard UI (Canopy)
                └── playbooks/
                    ├── site.yml      # Full stack orchestration
                    ├── trellis.yml   # Trellis only
                    └── canopy.yml    # Canopy only
```

## Target components

| Component | Description | Ansible role | Status |
|---|---|---|---|
| **Trellis** | Spring Boot backend server | `trellis/` | Current |
| **Canopy** | Orchard web UI | `canopy/` | Current |
| **Auth service** | Future authentication service | `auth/` | Planned |

The role structure is open-ended: adding a new component means creating a new
role directory and a matching playbook. No changes to existing roles required.

## Target platform

- **OS:** Ubuntu / Debian (apt-based)
- **Ansible**: community.general collection assumed available; no hard
  dependency on specific controller version beyond what `galaxy.yml` declares.

## Deployment topology

### Single-host (default)

The `single-host.yml` inventory applies all roles to one host. Run:

```sh
ansible-playbook -i inventory/single-host.yml collections/ansible_collections/orchard/cde/playbooks/site.yml
```

### Multi-host

The `multi-host.yml.example` inventory defines host groups:

```ini
[trellis]
trellis-node-1 ansible_host=10.0.0.1

[canopy]
canopy-node-1 ansible_host=10.0.0.2

[orchard:children]
trellis
canopy
```

Each per-component playbook targets its group:

```sh
ansible-playbook -i inventory/multi-host.yml collections/ansible_collections/orchard/cde/playbooks/trellis.yml
```

`site.yml` applies all component playbooks against their respective groups,
enabling a single-command full deploy on multi-host setups.

## Role contracts

### `common`

Sets up the base OS environment shared by all Orchard components:

- System package updates
- Docker runtime
- JVM (JDK 21+, matching Trellis requirements)
- Firewall rules for Orchard ports
- User/group for Orchard processes

Variables:
- `orchard_user` (default: `orchard`)
- `orchard_home` (default: `/opt/orchard`)
- `docker_version` (default: latest stable)

### `trellis`

Deploys and configures the Trellis Spring Boot server:

- Pulls the Trellis image (tag pinned to a released Orchard version, per
  arboretum standards)
- Creates `docker-compose` or systemd unit for the Trellis container
- Configures Trellis settings from Ansible vars (database URL, secrets from
  vault or env, TLS cert paths)
- Health check endpoint validation

Variables:
- `trellis_image_tag` — pinned to an Orchard release
- `trellis_port` (default: `8080`)
- `trellis_db_url`, `trellis_db_user`, `trellis_db_password` — database
  connection
- `trellis_tls_cert`, `trellis_tls_key` — optional TLS

### `canopy`

Deploys the Orchard UI:

- Pulls the Canopy image (pinned tag)
- Creates container config / systemd unit
- Connects to Trellis via configurable API endpoint
- Reverse proxy configuration (Caddy, nginx, or Trellis fronting)

Variables:
- `canopy_image_tag` — pinned to an Orchard release
- `canopy_port` (default: `3000`)
- `canopy_api_url` — Trellis API base URL
- `canopy_tls_cert`, `canopy_tls_key` — optional TLS

## Authoring standards (matches AGENTS.md)

- **Apache-2.0** — LICENSE and NOTICE at repo root cover all templates
- **No secrets** — database passwords, API tokens, TLS keys are Ansible vars
  (prompted, vaulted, or env-based). Sample inventory uses placeholders.
- **Pinned image tags** — every `image:` reference in roles pins a released
  Orchard version tag, never `latest` or a floating tag.
- **No provider defaults restated** — Ansible module defaults apply where
  sensible.

## Verification

CI will gate on:

```sh
ansible-lint collections/ansible_collections/orchard/cde/
ansible-playbook --syntax-check collections/ansible_collections/orchard/cde/playbooks/site.yml
```

Once molecule is added: `molecule test` for each role.

## Relationship to other templates

This is a **fourth standalone deployment method** — not a wrapper around
OpenTofu or Helm. A user picks Ansible or OpenTofu or Helm, not a combination.
The playbooks handle both provisioning (via Ansible modules) and configuration,
all in one pass.
