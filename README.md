# Arboretum

> Deploy your own Orchard — a curated collection of deployment templates + guides.

<div align="center">

[![CI](https://img.shields.io/github/actions/workflow/status/orchard-cde/arboretum/ci.yml?branch=main&logo=github&label=CI)](https://github.com/orchard-cde/arboretum/actions/workflows/ci.yml)
[![GitHub release](https://img.shields.io/github/v/release/orchard-cde/arboretum?logo=github&label=Release)](https://github.com/orchard-cde/arboretum/releases)
[![License](https://img.shields.io/github/license/orchard-cde/arboretum?logo=apache&label=License)](LICENSE)

</div>

Arboretum is the consumer-facing way to stand up [Orchard](https://github.com/orchard-cde/orchard),
a cloud development environment (CDE) platform. The metaphor is deliberate: an
arboretum is a tended collection of trees you walk through and pick from — and
that's exactly what this repo is. A set of ready-to-use deployment templates,
each paired with a guide. Pick the one that matches your environment and
bootstrap from it.

Every template is usable **by hand** — no special CLI required.

## Pick your path

Choose the template that matches where you want to run Orchard:

| Form factor | When to use it | Status |
|---|---|---|
| **Ansible** | You manage infrastructure with Ansible playbooks — Linux hosts, or your own Mac. | ✅ Available — [macOS guide](guides/ansible-macos-local.md), [gateway guide](guides/ansible-gateway-deployment.md). |
| **OpenTofu** | Stand up Orchard as infrastructure-as-code on AWS (ALB + single instance + RDS). | ✅ Available — [guide](guides/opentofu-aws-single-host.md). |
| **Helm / Kubernetes** | You already run a cluster. | ✅ Available (render-verified; no published images) — [guide](guides/helm-orchard.md). |
| **Shell bootstrap** | A fresh single VM, no orchestrator. | 🌱 Planned. |

Orchard and these templates are early-stage. Known problems are tracked in
[Issues](https://github.com/orchard-cde/arboretum/issues); check there before
filing a new one.

## Layout

Each template is self-contained — copy one `templates/<form-factor>/` directory,
read its guide, and deploy without touching the others. This `README.md` is a
router, not a tutorial: it points you to the guide for your environment.

```
arboretum/
├── README.md            # entry point — "pick your path"
├── templates/
│   ├── ansible/         # Ansible playbooks
│   ├── opentofu/        # AWS single-host
│   ├── helm/            # Kubernetes / Helm chart
│   └── bootstrap/       # shell scripts for a fresh single VM (planned, not yet present)
└── guides/              # one guide per template
```

## Scope

Arboretum tells you **how to deploy** Orchard. It deliberately does not:

- **hold** any live deployment or its infrastructure state — templates describe how to deploy, they don't track what you've deployed;
- **build** the images it deploys — image building is a separate concern in the [Orchard](https://github.com/orchard-cde/orchard) project (which component owns it is still TBD);
- **automate** the deploy — a future CLI orchestrator (`lumberjack`) will run these templates; for now, every template is usable by hand.

Templates never embed secrets. They take secrets as inputs (variables, env, or a
referenced secrets manager), and sample config uses obvious placeholders.

## License

Apache License 2.0 — see [`LICENSE`](LICENSE) and [`NOTICE`](NOTICE).

## Contributing

Issues and pull requests are welcome. Templates are authored to public-ready
standards (Apache-2.0, no secrets, environment-agnostic, OpenTofu over
Terraform); see [`AGENTS.md`](AGENTS.md) for the authoring standards.
