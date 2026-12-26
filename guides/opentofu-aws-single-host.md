# OpenTofu: AWS single-host

> **Experimental, not fully tested.** Expect rough edges, and check the
> [issues](https://github.com/orchard-cde/arboretum/issues) before you deploy.

Stand up Orchard on AWS with a single OpenTofu apply: an internet-facing ALB,
a single EC2 instance running Trellis + Canopy, and a managed RDS PostgreSQL
database. This guide covers the module at
[`templates/opentofu/aws-single-host/`](../templates/opentofu/aws-single-host/).

## Prerequisites

- An AWS account and credentials available to the AWS provider (e.g. via
  `AWS_ACCESS_KEY_ID`/`AWS_SECRET_ACCESS_KEY`, an `AWS_PROFILE`, or an
  assumed role) with permission to create VPC, EC2, ALB, Auto Scaling, RDS,
  S3, IAM, and SSM resources.
- [OpenTofu](https://opentofu.org/) >= 1.6.
- Network access to the AWS region you're deploying into.

## Quick start

```bash
cd templates/opentofu/aws-single-host
cp example.tfvars.example my.tfvars   # edit region + web_ingress_cidr
tofu init
tofu apply -var-file=my.tfvars
```

At minimum, edit `my.tfvars` to set:

- `region` — the AWS region to deploy into.
- `web_ingress_cidr` — the CIDR allowed to reach the ALB over HTTP (port 80).
  Restrict this to your office, VPN, or known client CIDR; don't leave it wide
  open.

When the apply finishes, open the `app_url` output in a browser. The
instance takes a few minutes after `apply` completes to finish bootstrapping
before the app responds — if it doesn't load right away, wait a bit and
retry.

## What it creates

- A minimal VPC (or bring-your-own network via `vpc_id` + `subnet_ids`).
- An internet-facing Application Load Balancer.
- A single-instance Auto Scaling Group running Ubuntu 26.04 (arm64), default
  size `t4g.large`, with IMDSv2 enforced. The Ubuntu release (`ubuntu_release`)
  and architecture (`instance_arch`) are also overridable, which is useful if
  you need to adjust the Canonical SSM AMI lookup path for a different
  release or arch (e.g. `x86_64` for non-Graviton instance types).
- An Amazon RDS PostgreSQL 16 instance (private, single-AZ).
- An S3 bucket holding a zip bundle of the Ansible template used to bootstrap
  the instance.
- An SSM `SecureString` parameter holding a generated database password.
- An IAM instance role for the EC2 instance.

On boot, the instance's User Data installs Ansible, pulls the bundle from
S3, fetches the database password from SSM, and runs the single-host Ansible
playbook against `localhost` with `--skip-tags postgres` (Postgres runs on
RDS, not on the box) and `proxy_serve_ui=true` (nginx serves the Canopy UI at
`/` and proxies `/api/` to Trellis). The playbook installs Trellis
(`trellis_version`, default `v0.9.0`) and Canopy (`canopy_version`, default
`v0.7.0`) from GitHub releases.

### Loopback alias (stopgap)

Before the playbook runs, User Data appends `127.0.0.1 <public host>` to
`/etc/hosts`. The public host is `record_name` when set, otherwise the ALB DNS
name. The instance then resolves its own public hostname to the local nginx.
Canopy fetches Fence's discovery document at startup, and the proxy check uses
the same hostname, so both work without a round trip through the ALB or its
security group. The alias is local to the instance; no DNS record changes.

This is a stopgap. It goes away when
[orchard-ui#191](https://github.com/orchard-cde/orchard-ui/issues/191) lands.

## Accessing the instance

SSH is closed by design — there's no security group ingress for port 22.
Use AWS Systems Manager Session Manager instead:

```bash
aws ssm start-session --target <instance-id>
```

Find `<instance-id>` via the ASG (`asg_name` output) or the EC2 console. The
instance role already includes the SSM managed policy needed for Session
Manager to work.

## Enabling HTTPS

The ALB listens on HTTP only. `certificate_arn` is rejected by variable
validation until browser sign-in over TLS is supported end to end; progress
is tracked in [arboretum issue #31](https://github.com/orchard-cde/arboretum/issues/31).

Optionally, point a DNS name at the ALB automatically:

```hcl
route53_zone_id = "Z0123456789ABCDEFGHIJ"
record_name     = "orchard.example.com"
```

This creates a Route53 alias record for `record_name` in the given hosted
zone, and `app_url` will reflect it.

## Bring-your-own VPC

To deploy into an existing VPC instead of letting the module create one, set
both:

```hcl
vpc_id     = "vpc-xxxxxxxx"
subnet_ids = ["subnet-aaaa", "subnet-bbbb"]
```

Provide at least two subnets across two Availability Zones — they're used
for both the ALB and the RDS subnet group. When `vpc_id` is unset, the
module creates its own minimal VPC using `vpc_cidr` (default
`10.0.0.0/16`).

## Remote state

The module ships with no backend configured — `tofu init` defaults to local
state. That's fine for a quick trial, but for real use, configure a remote
backend so state isn't only on your laptop. For example, with an S3 backend:

```bash
tofu init \
  -backend-config="bucket=my-tfstate-bucket" \
  -backend-config="key=orchard/aws-single-host/terraform.tfstate" \
  -backend-config="region=us-east-1" \
  -backend-config="dynamodb_table=my-tfstate-locks"
```

This requires a `backend "s3" {}` block in your own configuration (or a
`-backend-config` file) since the module itself doesn't declare one — add a
small wrapper module or root configuration that sets the backend, then
`source`s or calls this module.

## Known limitations

- **Ephemeral compute.** The EC2 instance holds no durable state of its
  own — if the ASG replaces it, the new instance re-runs the bootstrap from
  scratch. The database is durable (RDS), so application data survives
  instance replacement; anything stored only on the instance's local disk
  does not.
- **No tarball checksum verification yet.** The Trellis and Canopy release
  tarballs are downloaded and installed without checksum verification.
- **Single-AZ RDS.** The database is not Multi-AZ by default, so it has no
  automatic failover.
- **HTTP-only.** The ALB serves plain HTTP; `certificate_arn` is parked until
  [#31](https://github.com/orchard-cde/arboretum/issues/31) lands.
- **Standalone sign-in is open.** Without Google credentials, Fence signs in
  anyone who can reach the origin, so `web_ingress_cidr` is the access control.
- **The ALB is always-on.** It incurs cost for the lifetime of the
  deployment, independent of traffic.

## Hardening pointers

For anything beyond a quick trial, consider:

- Moving the instance to private subnets behind a NAT gateway, rather than
  exposing it directly in a public subnet.
- Enabling Multi-AZ for the RDS instance (`rds_instance_class` and related
  variables control instance sizing; Multi-AZ itself is not currently
  exposed as a variable — add it in your own fork if needed).
- Tightening `web_ingress_cidr` to the smallest CIDR that covers your actual
  clients.
- TLS is not supported yet (#31); keep the ALB restricted with
  `web_ingress_cidr`.

## Teardown

```bash
tofu destroy -var-file=my.tfvars
```

The S3 bundle bucket and RDS instance are both configured to be destroyable
without manual intervention (no deletion protection, no final snapshot
required), so `destroy` tears down everything cleanly.

## Nursery (dev-environment VMs)

With `enable_aws_nursery = true` (the default) the module creates what Trellis
needs to run seedling dev-environment VMs as EC2 instances:

- a **private subnet + NAT gateway** for seedlings (no public IPs; egress for
  image pulls),
- an **SSH keypair** (registered as an EC2 key pair; the private half is stored
  in SSM and also kept in OpenTofu state — treat state as sensitive, like the
  RDS password),
- a **security group** allowing SSH to seedlings only from the Trellis instance,
- **EC2 permissions** on the Trellis instance role
  (`RunInstances`/`Describe`/`Terminate`/`Start`/`DescribeRegions`/`CreateTags`).

**Add the provider (once, after apply).** Orchard keeps providers in its database,
so the module cannot configure this one for you
([#46](https://github.com/orchard-cde/arboretum/issues/46)). With `trowel` v0.9.0,
print the commands and run them:

```sh
tofu output -raw nursery_setup_commands
```

Until then, planting uses the seeded `qemu-local` provider, which this module does
not set up.

**Cost:** the NAT gateway is always-on (~$32/month) whenever the nursery is
enabled in the create-VPC path.

**Disable it:** set `enable_aws_nursery = false` — none of the above is created
and Trellis keeps its seeded providers.

**Bring-your-own VPC:** set `seedling_subnet_id` to a private subnet (with its
own egress) alongside `vpc_id`; the module creates no NAT in that mode.

**IAM note:** `RunInstances`, `TerminateInstances`, `StartInstances` and
`CreateTags` are granted on `*` for the MVP; tighten with tag
conditions for production.

**Ubuntu version:** seedlings use the latest Ubuntu LTS (amd64) tracked by
`var.ubuntu_release`; bump the variable when a new LTS releases.
