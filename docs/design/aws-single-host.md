# AWS Single-Host Deployment — Design

**Status:** Implemented (`templates/opentofu/aws-single-host/`, operational guide at
`guides/opentofu-aws-single-host.md`).

This document describes the architecture of the OpenTofu template that deploys
Orchard onto AWS as a single host. It is the durable reference for *why* the
pieces fit together the way they do; the guide covers *how* to run it.

## 1. Overview & goals

Deploy a complete, working Orchard control plane on AWS with one `tofu apply`:
the Trellis API server and the Canopy UI on a single EC2 instance behind a load
balancer, backed by managed PostgreSQL, able to provision dev-environment VMs
("seedlings") out of the box.

Design priorities, in order: **works end-to-end by default**, **secure defaults**
(no public database, no long-lived SSH keys in plaintext, least-privilege IAM),
**one obvious knob per decision**, and **bring-your-own where it matters**
(VPC, TLS, DNS, database sizing). It is deliberately a *single host* — not HA —
to keep the surface small; multi-host is future work (§14).

## 2. Topology

```
                 Internet
                    │
             ┌──────▼───────┐         :80 only (HTTP; TLS parked, issue #31)
             │  ALB (public)│
             └──────┬───────┘
                    │ :80
        ┌───────────▼─────────────────────────┐   single EC2 instance (ASG, min=max=1)
        │  nginx  (proxy role)                │
        │   /       → Canopy :3000            │   UI (orchard-ui-backend)
        │   /api/   → Canopy :3000 (session)  │   BFF proxies /api to Trellis
        │           → Trellis :8080 (bearer)  │   API (orchard-server)
        │   /auth/  → Fence :7779 (stripped)  │   OIDC issuer
        └───────┬─────────┬───────────────────┘
                │         │ :8080
                │         └────────────► Trellis ──► RDS PostgreSQL (private)
                │ (nursery)
                └── EC2 RunInstances ──► seedlings (private subnet, NAT egress)
```

The instance runs nginx (`:80`), Canopy (`:3000`), Trellis (`:8080`), Fence
(`:7779`) and Gateway (`:2222`) as systemd units installed by Ansible. Only
nginx is reachable from the ALB; the other services and PostgreSQL are never
exposed publicly.

## 3. Networking

- **Create-VPC (default):** a minimal VPC with two public subnets across AZs
  (for the ALB and the RDS subnet group) and an internet gateway.
- **Bring-your-own VPC:** set `vpc_id` + `subnet_ids` to skip VPC creation and
  attach to existing subnets.
- **Seedling network (nursery, §10):** when the nursery is enabled on a created
  VPC, a **private subnet + NAT gateway** are added so seedlings have outbound
  internet (image pulls) but no public IP. In BYO mode the operator supplies
  `seedling_subnet_id`.

Security groups form a strict chain: ALB accepts `:80` from
`web_ingress_cidr` (`:443` only once `certificate_arn` is unparked, issue
#31); the instance accepts `:80` only from the ALB SG; RDS accepts `:5432`
only from the instance SG; seedlings accept `:22` only from the instance
SG. Nothing accepts SSH from the internet — shell access is via SSM Session
Manager.

## 4. Request routing (single public origin)

The whole application answers on one origin (`orchard_public_origin`, the
ALB's HTTP address or `record_name`). nginx routes by path:

- `/api/` → **Canopy** (`:3000`) for browser sessions; → **Trellis**
  (`:8080`) when an `Authorization: Bearer` header is present. The full URI
  is forwarded (the `/api` prefix is preserved, because Trellis serves its
  controllers under `/api`).
- `= /api/health` and `= /api/auth/config` → **Trellis** always (ALB health
  check; `trowel` reads the issuer without a token).
- `= /auth/session` → **Canopy** (session check).
- `/auth/` → **Fence** (`:7779`), with the `/auth` prefix stripped.
- `/activate` and `= /oauth2/device_verification` → **Fence** unstripped,
  with `X-Forwarded-Prefix: /auth` (device-flow pages Fence advertises
  without the prefix, orchard #346).
- `/` → **Canopy** (`:3000`), which serves the UI.

Canopy (`orchard-ui-backend`) is a BFF: it proxies a signed-in browser's `/api`
calls to Trellis via `ORCHARD_CORE_BASE_URL` (the Trellis *origin*, no `/api`
suffix). Only bearer-carrying clients such as `trowel` reach Trellis through
nginx directly.

## 5. Compute

A single-instance Auto Scaling Group (`min = max = desired = 1`) with an ELB
health check and instance refresh, fronted by an ALB target group. The launch
template uses an ARM64 (Graviton) Ubuntu LTS AMI resolved from Canonical's SSM
parameter path, **IMDSv2 required**, and an **encrypted gp3 root volume**. The
ASG gives free instance replacement on failure and a clean rolling replace on
launch-template changes; it is not used for scaling.

## 6. Bootstrap flow

The instance is configured entirely at first boot via EC2 User Data, which:

1. installs Ansible and unzips the **Ansible bundle** staged in S3 (the bundle
   is built and uploaded by OpenTofu from `templates/ansible/`);
2. fetches secrets from **SSM Parameter Store** with shell tracing disabled,
   writing them to root-only staging files (never to the launch-template text
   or the cloud-init log);
3. runs the collection's `site.yml` against `localhost`, **skipping the
   `postgres` role** (the database is managed RDS), passing connection details
   and the nursery configuration as extra-vars;
4. removes the staged secret files.

## 7. Ansible collection

Configuration management lives in the `orchard.cde` collection
(`templates/ansible/`), reused unchanged by both by-hand installs and this
template. Roles: **common** (user, directories), **postgres** (skipped here),
**trellis** (API server + systemd unit + nursery config + SSH key placement),
**canopy** (UI backend + systemd unit), **proxy** (nginx single origin). The
template drives the roles purely through variables — no AWS-specific Ansible.

## 8. Database

Amazon RDS for PostgreSQL, private (`publicly_accessible = false`),
`storage_encrypted = true`, reachable only from the instance SG. The master
password is generated by OpenTofu and stored as an SSM SecureString; Trellis
receives the JDBC URL, user, and password at bootstrap.

## 9. Secrets & IAM

Secrets never appear in the launch template. OpenTofu generates them and stores
them as **SSM SecureString** parameters (`db_password`, and the nursery
`seedling_ssh_key`); User Data fetches them with tracing off. The instance role
grants least privilege: SSM Session Manager (`AmazonSSMManagedInstanceCore`),
`s3:GetObject` on the bundle object, `ssm:GetParameter` on exactly the
parameters it needs, and — when the nursery is enabled — the EC2 actions below.

## 10. AWS EC2 nursery (dev-environment VMs)

Enabled by default (`enable_aws_nursery = true`) so a fresh deployment can
provision seedlings immediately. Trellis's EC2 nursery provider is configured
via `ORCHARD_NURSERY_PROVIDER=aws` and `ORCHARD_NURSERY_AWS_*` env vars, and the
template provisions everything it needs:

- an **SSH keypair**: OpenTofu generates an ED25519 key, registers the public
  half as an EC2 key pair, and stores the private half in SSM. The `trellis`
  role places it on the box (owned by the `orchard` user) so Trellis can SSH to
  seedlings as `cultivator`;
- a **private subnet + NAT** for seedlings (§3), `ip-mode = PRIVATE`;
- a **seedling security group** allowing `:22` only from the instance SG;
- an **x86_64 seedling AMI** (matching the default t3.\* instance-type mapping),
  resolved from Canonical SSM for the same Ubuntu LTS the host tracks;
- **EC2 IAM** on the instance role: `RunInstances`, `DescribeInstances`,
  `TerminateInstances`, `StartInstances`, `DescribeRegions`, `CreateTags`.
  Credentials resolve via the AWS SDK default chain (the instance role).

Setting `enable_aws_nursery = false` creates none of the above and leaves
Trellis on its default provider — a clean opt-out.

Two deliberate MVP trade-offs are documented in the guide: `RunInstances` is
granted on `*` (tighten with tag conditions for production), and the generated
private key lives in OpenTofu state (treat state as sensitive, as with the RDS
password).

## 11. TLS & DNS

The ALB serves HTTP only: `certificate_arn` is parked (rejected by variable
validation) until browser sign-in over TLS lands (issue #31). Optionally pass `route53_zone_id` +
`record_name` for an alias record to the ALB. A variable precondition ensures a
`record_name` is not requested without a hosted zone.

## 12. Configuration

Key variables (see `variables.tf` for the full set and defaults):

| Variable | Purpose |
|---|---|
| `region` | AWS region |
| `vpc_id` / `subnet_ids` | Bring-your-own VPC (else a minimal VPC is created) |
| `web_ingress_cidr` | Who may reach the ALB |
| `instance_type` / `ubuntu_release` | Host sizing / Ubuntu LTS (arm64) |
| `rds_*` | Database engine version, class, storage |
| `certificate_arn` / `route53_zone_id` / `record_name` | TLS + DNS |
| `enable_aws_nursery` | Master toggle for the EC2 nursery |
| `seedling_subnet_id` / `seedling_ami_id` / `seedling_ip_mode` | Nursery overrides |
| `trellis_version` / `canopy_version` | Orchard release tags to install |

The single latest-LTS knob `ubuntu_release` drives both the host (arm64) and the
seedling (amd64) AMIs; bump it when a new Ubuntu LTS ships.

## 13. Operations

- **Shell access:** SSM Session Manager (no open SSH port).
- **Health:** the ALB target group checks `/api/health` (Trellis's health
  endpoint, reached through nginx).
- **Updates:** changing the launch template rolls the ASG instance; changing
  `trellis_version`/`canopy_version` reinstalls on the next boot.
- **Teardown:** `tofu destroy`. The S3 bundle bucket is `force_destroy`; RDS
  skips the final snapshot (MVP).

## 14. Known limitations & future work

- **Single host, no HA.** Multi-host would refactor the roles into reusable
  modules with real backend/upstream addressing.
- **NAT gateway cost** (~$32/mo) whenever the nursery runs on a created VPC.
- **Broad nursery IAM** (`RunInstances` on `*`) — tighten with tag conditions.
- **Static SSH key** for seedlings. A future option is EC2 Instance Connect for
  ephemeral, AWS-managed keys, which would remove the keypair and its SSM
  secret — but that requires an upstream Trellis change (the nursery currently
  uses a static key path), so it is not done here.
- **Binary tarball install** of Trellis/Canopy from GitHub releases; an
  image-based deployment path is future work.
