# Arboretum — Agent Context

## What this repo is

Arboretum is the **"deploy your own Orchard" starter kit**: a curated collection
of deployment templates, each paired with a guide. Users pick the template that
matches their environment and bootstrap from it. The root `README.md` is a
router, not a tutorial — it sends the reader to the guide for their environment.

OpenTofu is the initial (MVP) template; Helm and a shell bootstrap follow. Every
template must be usable **by hand**, with no CLI required.

## What this repo is NOT

| Concern | Where it lives instead |
|---|---|
| Building the container images templates pull | a separate concern in the [`orchard-cde/orchard`](https://github.com/orchard-cde/orchard) project (which component owns it is TBD) |
| The bootstrap CLI orchestrator that *runs* templates | `lumberjack` (future — not built yet) |
| App / engine / UI source | the feature repos (`orchard`, `orchard-ui`, …) |
| Live deployment / infrastructure state | not tracked here at all — templates describe *how* to deploy, not *what* is deployed |
| Secrets of any kind | a secrets manager |

The guardrail: arboretum tells a user **how to deploy**; it never *holds* a live
deployment, never *builds* what it deploys, and (for now) never *automates* the
deploy. Each of those is a different repo.

## Scope — what belongs here

| Belongs | Does not belong |
|---|---|
| Deployment templates (OpenTofu, Helm, shell bootstrap) | Image builds, the orchestrator CLI, app source |
| One deploy guide per template | Live deployment / infra state, secrets |
| Root `README.md` routing users to the right template | |
| Example / sample config (non-secret, placeholders only) | |

## Authoring standards

Author every template as if the repo were already public:

- **Apache-2.0** + the required-files set (`LICENSE`, `NOTICE`, `AGENTS.md`,
  `.gitignore`, `.github/dependabot.yml`, `.github/workflows/ci.yml`).
- **No secrets, ever.** Templates take secrets as inputs (variables, env, or a
  referenced secrets manager); they never embed them. Sample config uses obvious
  placeholders.
- **Environment-agnostic.** No hardcoded environment-specific URLs — everything
  parameterized via variables / workspace-aware values.
- **Omit provider defaults.** Don't restate acceptable defaults; let them apply.
- **OpenTofu, not Terraform** for any IaC template — both to sidestep the
  HashiCorp BUSL license and so published templates carry no licensing caveats
  for downstream users. CI gates on `tofu validate` (and `helm lint` once
  present), not a build — there's nothing to compile.
- **Pin image references to released Orchard tags**, not floating tags, so a user
  deploying an old template gets a coherent image set.
  - ⚠️ **Not yet available:** Orchard releases currently publish native-binary
    tarballs, not registry images. A published-images pipeline is future work
    (tracked in `operations/future-plans.md`). Until it lands, image-based
    templates are blocked on it — which is why the repo ships scaffolding first.

## Keeping templates current

Templates reference released Orchard image tags and assume a given Orchard
release, so they **drift as releases ship**. Reconciliation is a **pull process**, swept on a
cadence tied to releases (mirroring `operations/runbooks/website-sync.md`):
nothing breaks if a sweep is skipped — the next sweep just covers a wider window.

## Naming convention

Orchard uses orchard / gardening terminology throughout (Grove, Seedling, Fruit,
Trellis, Nursery, …). Rather than duplicate it, see the canonical table in
[`orchard-cde/orchard/AGENTS.md`](https://github.com/orchard-cde/orchard/blob/main/AGENTS.md).
Names relevant here: **Trellis** (the Spring Boot server that templates deploy),
**Lumberjack** (the future CLI that will run these templates), **Arboretum**
(this repo).

## Authoritative design

The full design and operating model for this repo lives in the operations
runbook `runbooks/arboretum.md` (private `orchard-cde/operations` repo).
