# Helm: Orchard on Kubernetes

Deploy the Orchard control plane (Trellis, Canopy, Fence, Gateway) onto a Kubernetes
cluster with the chart at [`templates/helm/orchard/`](../templates/helm/orchard/).

## Status

- **Orchard publishes images to `ghcr.io/orchard-cde`** for amd64 and arm64:
  `orchard-trellis`, `orchard-fence` and `orchard-gateway` with each Orchard release, and
  `orchard-ui-backend` (Canopy) with each orchard-ui release, which is numbered separately.
  The chart still has no image defaults: `image.repository` and `image.tag` are required
  inputs for all four services. The chart was installed once into a kind cluster with
  locally built v0.7.0 images, not the published ones; the OIDC discovery, authorize redirect, device flow, Trellis token validation
  and Canopy session endpoint were verified through the Ingress. TLS, the signing-key
  generator Job, native Trellis, Gateway SSH and groves were not. Beyond that install the
  chart is verified by rendering and assertions only
  (`sh templates/helm/orchard/tests/run-all.sh`). See Known open items for the limits.
- The chart runs the control plane only and configures no provider; see Kubernetes groves
  for adding one. A v0.7.0 native
  Trellis image exits at startup in a pod (its QEMU startup runner is compiled in and
  cannot be disabled). A v0.7.0 jar-mode image starts with
  `ORCHARD_NURSERY_PROVIDER=container` supplied by the image. Orchard `main` after
  PR #351 removes both limits.
- Every image reference in this guide is a placeholder (`registry.example.com/...`).

## Prerequisites

- Helm 4 (tested with v4.3.2). Helm 3 is untested.
- `kubectl`, with a kubeconfig for the target cluster.
- A Kubernetes 1.35 cluster (the chart's `kubeVersion` floor) and an ingress
  controller. The chart renders an `Ingress`; it does not install a controller.
- A PostgreSQL server reachable from the cluster. The chart does not deploy one.
- Images for Trellis, Canopy, Fence and Gateway: the published ones, or your own (see
  Status).
- Unless you provide the signing key yourself (see Fence signing key), an image that
  generates it.

## Database

Create the role and database on the PostgreSQL server. The chart only consumes them.

```sql
CREATE USER orchard WITH PASSWORD 'REPLACE_WITH_DB_PASSWORD';
CREATE DATABASE orchard OWNER orchard;
```

Set `trellis.database.url` to a JDBC URL, `jdbc:postgresql://host:5432/orchard`. The
render fails for any value that does not start with `jdbc:postgresql://`.
`trellis.database.username` defaults to `orchard`; the password comes from the Trellis
Secret below.

## Secrets

The chart never creates or reads these. Create the target namespace with your usual
tooling, then one Secret per service, named in `trellis.existingSecret`,
`fence.existingSecret` and `gateway.existingSecret`. No Secret is loaded whole into the
environment: each env key below is mapped by name (`secretKeyRef`) to the env var of the
same name, and file keys are only mounted. Every listed key must exist in its Secret, or
the pod does not start; other keys in the Secret are ignored. Use env files so values
stay out of the process list and shell history; write them with `umask 077` and delete
them afterwards.

| Secret | Key | Use | Notes |
|---|---|---|---|
| Trellis | `SPRING_DATASOURCE_PASSWORD` | env var | the `orchard` role's password |
| Fence | `FENCE_CLIENT_SECRET` | env var | |
| Fence | `FENCE_GATEWAY_CLIENT_SECRET` | env var | must equal Gateway's `GATEWAY_OAUTH2_CLIENT_SECRET` |
| Fence | `GOOGLE_CLIENT_ID`, `GOOGLE_CLIENT_SECRET` | env vars | keys optional; values may be empty |
| Gateway | `GATEWAY_OAUTH2_CLIENT_SECRET` | env var | must equal Fence's `FENCE_GATEWAY_CLIENT_SECRET` |
| Gateway | `gateway-host-key` | file | mounted read-only as the SSH host key; never in the environment |

```bash
umask 077
GATEWAY_SECRET=$(openssl rand -hex 32)

printf 'SPRING_DATASOURCE_PASSWORD=%s\n' 'REPLACE_WITH_DB_PASSWORD' > trellis.env
printf 'FENCE_CLIENT_SECRET=%s\nFENCE_GATEWAY_CLIENT_SECRET=%s\nGOOGLE_CLIENT_ID=\nGOOGLE_CLIENT_SECRET=\n' \
  "$(openssl rand -hex 32)" "$GATEWAY_SECRET" > fence.env
printf '%s' "$GATEWAY_SECRET" > gateway.secret
ssh-keygen -t ed25519 -N '' -C '' -f gateway-host-key

kubectl -n orchard create secret generic orchard-trellis-secrets --from-env-file=trellis.env
kubectl -n orchard create secret generic orchard-fence-secrets --from-env-file=fence.env
kubectl -n orchard create secret generic orchard-gateway-secrets \
  --from-file=GATEWAY_OAUTH2_CLIENT_SECRET=gateway.secret \
  --from-file=gateway-host-key=gateway-host-key

rm -f trellis.env fence.env gateway.secret gateway-host-key gateway-host-key.pub
```

The Gateway host key format is whatever the Gateway image expects; the `ssh-keygen`
line is an example, not a verified match. If the two client secrets differ, Gateway
cannot authenticate to Fence.

Fence's Google login is optional. `fence.standaloneProfile` defaults to `true`, which
runs Fence with the `standalone` Spring profile (`SPRING_PROFILES_ACTIVE=standalone`).
The chart cannot read the Google credentials inside the Secret, so it does not infer the
profile; set it `false` when you supply real Google credentials. With real credentials, register
`<scheme>://<ingress.host>/auth/login/oauth2/code/google` as the authorized redirect URI
(Spring's default callback path under the `/auth` context path; not verified against
Google). The Ansible template handles the prefix differently: its proxy strips `/auth/`
and forwards `X-Forwarded-Prefix`, while the chart runs Fence under a servlet context
path, so a Fence setting that depends on the prefix is configured differently in each.

## Fence signing key

Fence loads its signing key from `signing-key.jwk` in a Secret mounted read-only, so the
Secret must exist before the Fence pod starts. Two ways to provide it:

**Bring your own.** Create a Secret with key `signing-key.jwk` holding a JWK Set
(`{"keys":[...]}` with a private signing key; a bare JWK does not load) and set
`fence.signingKey.existingSecret` to its name. Nothing is generated. Required if you run
more than one Fence replica.

**Generate it.** With `fence.signingKey.existingSecret` empty, a `pre-install` and
`pre-upgrade` hook Job runs an image you supply, `fence.signingKey.generator.image`
(`repository` and `tag` required; no default), using a hook-created ServiceAccount, Role
and RoleBinding. The Secret is named `<release>-fence-signing-key`. The Role, in the
release namespace, has two rules: `create` on Secrets, not name-scoped because Kubernetes
cannot scope `create` by name; and `get` on that one Secret only (`resourceNames`). It
grants no `list`, `watch`, `update`, `patch` or `delete`.

Because `create` cannot be name-scoped, the generator image could create any Secret in
the release namespace while the hook runs, not only the signing Secret. Whether that
extends to Secret types with side effects, such as a ServiceAccount token Secret, is
unverified on Kubernetes 1.35. This is within the trust boundary above: you supply and
trust the image. The generator contract:

- It reads `SIGNING_KEY_SECRET_NAME` (the Secret name) and `POD_NAMESPACE` (the
  namespace) from its environment.
- It exits 0 and changes nothing if that Secret already exists.
- Otherwise it creates the Secret in `POD_NAMESPACE` with key `signing-key.jwk` holding
  a JWK Set that includes a private signing key, then exits 0.
- It runs as non-root with a read-only root filesystem, all capabilities dropped, and
  only the in-pod ServiceAccount token for API access.

Arboretum does not build, publish or maintain this image, and nothing here can verify
one. The chart's side of the contract is asserted; the image's side is not.

Because the generator creates the Secret and Helm never renders it, Helm does not own
it. The key is generated once and survives `helm upgrade` and uninstall, so tokens
already issued stay valid across upgrades. Rotating the key means deleting the Secret and
upgrading again, which invalidates issued tokens. Hooks run only when Helm performs the
install or upgrade itself; a pipeline that renders the chart and applies the output
separately never runs the generator, so set `fence.signingKey.existingSecret` there.
With a generated key, `fence.replicas` above 1 fails the render, because the key would
not be shared safely across pods.

## Values file

Copy [`values.example.yaml`](../templates/helm/orchard/values.example.yaml) and replace
every value. These keys are required; the render fails without them:

| Key | Notes |
|---|---|
| `trellis.image.*`, `canopy.image.*`, `fence.image.*`, `gateway.image.*` | `repository` and `tag` each |
| `trellis.database.url` | `jdbc:postgresql://...` |
| `trellis.existingSecret`, `fence.existingSecret`, `gateway.existingSecret` | Secret names from above |
| `ingress.host` | hostname served by the Ingress |
| `fence.signingKey.generator.image.*` | only when `fence.signingKey.existingSecret` is empty |

Optional keys and their defaults: `canopy.replicas`, `fence.replicas` and
`gateway.replicas` (1 each; `trellis.replicas` is fixed at 1 and the render fails
otherwise), `trellis.port` (8080),
`canopy.port` (3000), `fence.port` (7779), `gateway.port` (2222, SSH),
`gateway.adminPort` (8081), `fence.clientId` (`orchard-ui`), `gateway.oauth2ClientId`
(`orchard-gateway`), `fence.standaloneProfile` (`true`), `gateway.service.type`
(`ClusterIP`), `ingress.className` (empty), `ingress.tls.secretName` (empty),
`trellis.knothole.storage` (`1Gi`, PVC for Trellis's knothole vault and master key),
`trellis.knothole.storageClassName` (empty, default class), `trellis.podSecurityContext`
(`runAsUser: 1000`, `runAsGroup: 1000`; see the volume ownership paragraph below). Every
service gets `SERVER_FORWARD_HEADERS_STRATEGY=framework`, so `X-Forwarded-*` headers from
the Ingress are honoured.

With `fsGroup` set, the chart also sets `fsGroupChangePolicy: OnRootMismatch` unless you
set the policy yourself. Trellis requires `/var/lib/orchard/knothole` (the directory holding
`master.key`) and the `vault` directory inside it to be exactly `rwx------`, and `master.key`
and every vault entry to be exactly `rw-------`. kubelet's default policy, `Always`, adds group
permissions to every file on each mount, so Trellis rejects them after the next restart. Set
`fsGroup` before the first install: changing it later triggers the recursive ownership
change once.

Trellis runs as uid 1000. Use `fsGroup: 1000` only for a new, empty volume that uid 1000
cannot write. For an existing volume written as uid 10001, do not add `fsGroup`; change its
owner instead. The steps below scale Trellis to zero, run a one-off root Job that mounts the
knothole claim and changes its owner (modes unchanged), delete the Job, then upgrade.

The commands assume the release name `orchard`; with another name, change the Deployment,
claim and release names and the `instance` label to match.

```bash
NS=orchard
# 1. Scale Trellis to zero.
kubectl -n "$NS" scale deployment/orchard-trellis --replicas=0
kubectl -n "$NS" wait --for=delete pod -l app.kubernetes.io/instance=orchard,app.kubernetes.io/component=trellis --timeout=5m
# 2. Change the owner of the knothole volume from a one-off root Job.
kubectl -n "$NS" apply -f - <<'EOF'
apiVersion: batch/v1
kind: Job
metadata:
  name: knothole-chown
spec:
  backoffLimit: 0
  template:
    spec:
      restartPolicy: Never
      securityContext:
        runAsUser: 0
      containers:
        - name: chown
          image: REPLACE_WITH_IMAGE_THAT_HAS_SH_AND_CHOWN
          command: ["sh", "-c", "chown -R 1000:1000 /var/lib/orchard"]
          volumeMounts:
            - name: knothole
              mountPath: /var/lib/orchard
      volumes:
        - name: knothole
          persistentVolumeClaim:
            claimName: orchard-trellis-knothole
EOF
# 3. Wait for the Job, then delete it and its pod before the upgrade reattaches the volume.
#    If the values file sets trellis.podSecurityContext.fsGroup, remove it before running this.
kubectl -n "$NS" wait --for=condition=complete job/knothole-chown --timeout=5m &&
kubectl -n "$NS" delete job knothole-chown --cascade=foreground &&
# 4. Upgrade.
helm upgrade orchard REPLACE_WITH_CHART -n "$NS" -f REPLACE_WITH_VALUES_FILE
```

The chart rejects `trellis.replicas=0`, so step 1 scales the Deployment directly; the final
`helm upgrade` restores the replica count from your values. If the `complete` wait fails or
times out, the delete and the upgrade are skipped and Trellis stays at zero replicas: read the
Job's logs with your usual tooling, then run the delete from step 3 before retrying.

The namespace's Pod Security level must admit a root pod for the one-off step; do not loosen
it cluster-wide to do so.

If `fsGroup` was already applied to a volume that holds data, kubelet has added group
permissions to the `knothole` directory, the vault and its entries, and `master.key`. Run the same four steps with one change: in step 2,
replace the Job's `command` line with
`command: ["sh", "-c", "chown -R 1000:1000 /var/lib/orchard && chmod 700 /var/lib/orchard/knothole /var/lib/orchard/knothole/vault && chmod 600 /var/lib/orchard/knothole/master.key && find /var/lib/orchard/knothole/vault -type f -exec chmod 600 {} +"]`,
so both directories end up `rwx------` and `master.key` and the vault entries `rw-------`.
Removing `fsGroup` from the values file is required in this case: if it stays, the next mount
adds the group permissions back.

Platforms that assign their own uids can set `trellis.podSecurityContext.runAsUser` and
`runAsGroup` to `null`; the chart then omits both keys.

`helm uninstall` leaves the knothole PVC in place (`helm.sh/resource-policy: keep`); a
reinstall with the same release name and namespace adopts it, a different release name
fails because the PVC already exists. Delete the PVC to discard the vault. Back up `master.key`
(`/var/lib/orchard/knothole/master.key` in the Trellis pod): the vault is unreadable
without it.

```yaml
trellis:
  image:
    repository: registry.example.com/orchard/trellis
    tag: REPLACE_WITH_TAG
  existingSecret: orchard-trellis-secrets
  database:
    url: jdbc:postgresql://db.example.internal:5432/orchard
canopy:
  image:
    repository: registry.example.com/orchard/canopy
    tag: REPLACE_WITH_TAG
fence:
  image:
    repository: registry.example.com/orchard/fence
    tag: REPLACE_WITH_TAG
  existingSecret: orchard-fence-secrets
  signingKey:
    generator:
      image:
        repository: registry.example.com/orchard/key-generator
        tag: REPLACE_WITH_TAG
gateway:
  image:
    repository: registry.example.com/orchard/gateway
    tag: REPLACE_WITH_TAG
  existingSecret: orchard-gateway-secrets
ingress:
  host: orchard.example.internal
  className: REPLACE_WITH_INGRESS_CLASS
  tls:
    secretName: orchard-tls-example
```

`ingress.className` is yours to set to match your controller. The chart does not use
any controller's host ports (for example Traefik's 80 and 443) and assumes nothing
about them. `ingress.tls.secretName` names an existing TLS Secret for `ingress.host`;
you create it.

Plain HTTP: with `ingress.tls.secretName` empty, no TLS block is rendered, the Ingress
serves plain HTTP, and every public URL switches to `http://`: Fence's `FENCE_ISSUER`
and `FENCE_REDIRECT_URI`, Canopy's `ORCHARD_FENCE_ISSUER_URI` and Trellis's issuer URI.
Canopy's session cookie is not marked Secure. `NOTES.txt` prints a warning. Do not expose
such a deployment beyond a trusted network.

The Ingress routes `/api` (prefix) to Trellis; `/auth/session` (exact) to Canopy;
`/auth` (prefix) to Fence; and `/` to Canopy. The exact match is what keeps
`/auth/session` off Fence.

## Kubernetes groves

Optional, off by default. With it, Orchard runs each grove as a pod that is the dev
container itself, in a namespace of the cluster that runs the control plane. Its image is
built in the same namespace by a short-lived plant pod, with no registry. Which namespace
is set on each Orchard provider instance; the chart can set namespaces up, or you can by
hand.

**Security.** No pod is privileged and none mounts a ServiceAccount token. A grove pod
starts as root. The plant pod runs the repository's `Dockerfile` with rootless BuildKit,
whose container has seccomp and AppArmor unconfined. Pod Security cannot except one
container, so a grove namespace is at its `privileged` level and the admission policy
`orchard-grove-baseline` applies the `baseline` rules to its pods instead, with that one
exception. A namespace labelled `privileged` without the policy admits privileged pods.
The chart adds no NetworkPolicy for grove pods, so they can reach the control plane's
Services directly, bypassing the Ingress (see Known open items on forwarded-header trust
and native Trellis authentication).

Requirements:

- Trellis and Gateway images built from an Orchard version with the unprivileged
  Kubernetes provider (v0.8.0 and earlier do not have it).
- Kubernetes 1.30 or later for the admission policy (the chart already requires 1.35).
- A default StorageClass, or one named on the provider instance, whose volumes allow
  `chown` as root and program execution.
- An API server that serves the `v5.channel.k8s.io` exec protocol.
- A network plugin that enforces NetworkPolicy; without one the plant pod policy does
  nothing.
- Nodes that allow unprivileged user namespaces. Ubuntu 23.10 and later restricts them
  through AppArmor: if `sysctl kernel.apparmor_restrict_unprivileged_userns` prints `1`,
  set it to `0`. BuildKit also needs user IDs up to 165535 on the node.
- Network access from plant pods to the Git server, an apt mirror, an npm registry and
  the image registries the devcontainer uses.

Set, in your values file:

```yaml
groves:
  enabled: true
  namespaces:
    - name: orchard-groves
```

| Key | Default | Notes |
|---|---|---|
| `groves.namespaces` | `[]` | namespaces the chart sets up; may be empty |
| `groves.namespaces[].name` | required | grove pods, plant pods and volumes |
| `groves.createNamespaces` | `true` | see below |
| `groves.createAdmissionPolicy` | `true` | see Admission policy |
| `groves.networkPolicy.blockedCIDRs` | private, shared and link-local ranges | what plant pods cannot reach |

For each entry the chart creates the namespace with the labels `orchard.org/groves=true`
and `pod-security.kubernetes.io/enforce=privileged`, the RoleBindings below and the plant
pod NetworkPolicy. It keeps the namespace on `helm uninstall`. No namespace may appear
twice in the list or be the release namespace. If a namespace already exists, set
`groves.createNamespaces` to `false` and label it yourself, once the admission policy is
applied:

```bash
kubectl label namespace orchard-groves orchard.org/groves=true pod-security.kubernetes.io/enforce=privileged
```

The policy then applies to every pod of that namespace, so do not use one that runs other
workloads.

Trellis and Gateway each get a ServiceAccount, with its token mounted in their pods. The
chart renders these ClusterRoles (names for the release name `orchard`) and no
ClusterRoleBinding, so they grant nothing outside the namespaces that bind them:

| ClusterRole | Service | Bound in | Resources | Verbs |
|---|---|---|---|---|
| `orchard-trellis-groves` | Trellis | grove | `pods` | `create`, `get`, `list`, `delete` |
| | | | `pods/exec` | `create`, `get` |
| | | | `persistentvolumeclaims` | `create`, `get`, `update`, `delete` |
| | | | `events` | `list` |
| `orchard-gateway-groves` | Gateway | grove | `pods/exec` | `create`, `get` |

ClusterRole names are cluster-wide: two releases with the same name cannot both enable
groves in one cluster.

### Admission policy

The chart installs the ValidatingAdmissionPolicy `orchard-grove-baseline` and its binding,
which selects namespaces labelled `orchard.org/groves=true`. Its source is
[`files/grove-admission-policy.yaml`](../templates/helm/orchard/files/grove-admission-policy.yaml),
a copy of orchard's `deploy/kubernetes/grove-admission-policy.yaml`;
`sh templates/helm/orchard/tests/policy-drift.sh` compares it with orchard's `main`, or
with a file given as its argument.

Both objects are kept on `helm uninstall`, because the grove namespaces are kept. Their
names are fixed, so a cluster has one copy: set `groves.createAdmissionPolicy` to `false`
if an admin applied orchard's file, or another release installed the policy.

### Without cluster-admin

With `groves.enabled=true` the chart creates cluster-scoped objects (the admission policy
and its binding, two ClusterRoles, the listed Namespaces) and RoleBindings in the grove
namespaces. If you may not create those, have a cluster admin run the install and each
upgrade. To show the admin what will be created:

```bash
helm template orchard templates/helm/orchard --namespace orchard --values my-values.yaml
```

An admin who wants to own the policy and the namespaces can set them up first, with the
command below for the policy and the commands under A namespace set up by hand, and you
then set `groves.createAdmissionPolicy=false`. The install still creates the ClusterRoles.

```bash
kubectl apply -f templates/helm/orchard/files/grove-admission-policy.yaml
```

### A namespace set up by hand

These commands are for release `orchard` in namespace `orchard`; the post-install notes
print them with your release's names and your `blockedCIDRs`. They set up `my-groves`.
Apply the admission policy first. Do not also list the namespace in `groves.namespaces`:
Helm refuses to take over objects it did not create.

```bash
kubectl create namespace my-groves
kubectl label namespace my-groves orchard.org/groves=true pod-security.kubernetes.io/enforce=privileged
kubectl create rolebinding orchard-trellis-groves -n my-groves --clusterrole=orchard-trellis-groves --serviceaccount=orchard:orchard-trellis
kubectl create rolebinding orchard-gateway-groves -n my-groves --clusterrole=orchard-gateway-groves --serviceaccount=orchard:orchard-gateway
kubectl apply -f - <<'EOF'
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: orchard-plant-pods
  namespace: my-groves
spec:
  podSelector:
    matchLabels:
      orchard.org/role: plant
  policyTypes: ["Ingress", "Egress"]
  egress:
    - ports:
        - protocol: UDP
          port: 53
        - protocol: TCP
          port: 53
    - to:
        - ipBlock:
            cidr: 0.0.0.0/0
            except:
              - 10.0.0.0/8
              - 172.16.0.0/12
              - 192.168.0.0/16
              - 100.64.0.0/10
              - 169.254.0.0/16
        - ipBlock:
            cidr: "::/0"
            except:
              - fc00::/7
              - fe80::/10
EOF
```

### Plant pod network policy

Orchard creates no NetworkPolicy; the chart adds one for plant pods, which run a
repository's code. They accept no connections (Trellis reaches them through the API
server's exec). They may send DNS queries (port 53, to any address) and connect to any
address outside `groves.networkPolicy.blockedCIDRs`. The default list is the private ranges
(`10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`), `100.64.0.0/10`, `169.254.0.0/16`,
`fc00::/7` and `fe80::/10`.

Check that it covers your cluster's pod, Service and node addresses: a cluster that uses
public ranges must add them. It also blocks a Git server, apt mirror, npm registry,
image registry or proxy on a private address. To allow one, either add your own
NetworkPolicy in the grove namespace with an egress rule for it (policies add up), or
replace the list; a value replaces the whole list.

### Provider instance

After the install, add a provider instance for the namespace and make it the default. The chart does
neither. Run these with `trowel` pointed at this deployment (`--server` or
`ORCHARD_SERVER_URL`) and signed in:

```bash
trowel provider add kubernetes --name cluster --namespace orchard-groves
trowel provider default cluster
```

Add `--storage-class REPLACE_WITH_STORAGE_CLASS` if the cluster has no default StorageClass.
Leave `--kubeconfig` unset, so Trellis uses its pod's ServiceAccount. The namespace must
be set up, by the chart or by hand: Trellis is refused anywhere else. Gateway takes no
provider settings; it serves SSH to groves of this cluster with its own ServiceAccount.

`helm uninstall` removes the ClusterRoles, ServiceAccounts and the RoleBindings and
NetworkPolicies the chart made, not the admission policy and its binding, the namespaces,
the grove pods and volumes in them, or anything made by hand. Clear groves before
uninstalling.

## Install

```bash
helm upgrade --install orchard templates/helm/orchard \
  --namespace orchard \
  --values my-values.yaml \
  --wait --timeout 10m
```

The release name sets resource names: with `orchard` they are `orchard-trellis`,
`orchard-canopy`, `orchard-fence` and `orchard-gateway`. A release name that does not
contain `orchard` yields `<release>-orchard-<service>`.

Trellis restarts with a short outage on `helm upgrade`: its Deployment uses the
`Recreate` strategy because the knothole volume is ReadWriteOnce.

On a Rancher-managed cluster the same commands apply: point `kubectl` and Helm at that
cluster's kubeconfig, or pass `--kubeconfig` and `--kube-context`.

## Verify

```bash
kubectl -n orchard get pods -l app.kubernetes.io/instance=orchard
kubectl -n orchard wait --for=condition=Available deployment -l app.kubernetes.io/instance=orchard --timeout=300s
kubectl -n orchard get ingress
```

Health checks, each in its own terminal, with the `curl` run from the workstation:

```bash
kubectl -n orchard port-forward svc/orchard-trellis 8080:8080
curl -fsS http://localhost:8080/actuator/health

kubectl -n orchard port-forward svc/orchard-fence 7779:7779
curl -fsS http://localhost:7779/auth/actuator/health

kubectl -n orchard port-forward deploy/orchard-gateway 8081:8081
curl -fsS http://localhost:8081/actuator/health
```

Use the ports you configured if they differ from the defaults. The Gateway admin port
(`gateway.adminPort`, 8081) is in no Service, hence the Deployment target. The Ingress
does not route `/actuator`, so health is not reachable through it; `/` goes to Canopy.
Gateway SSH is exposed by Service `orchard-gateway` on `gateway.port`, with the type set
by `gateway.service.type`.

## Known open items

- **Forwarded-header trust.** `framework` trusts `X-Forwarded-*` from any client that can
  reach a pod, not only the Ingress. The Ingress must be the only path to the services;
  a client that reaches a pod directly can set those headers itself.
- **Gateway internal SSH key.** The Ansible role sets `GATEWAY_INTERNAL_SSH_KEY_PATH`;
  the chart does not. Whether Gateway needs it at startup is unverified. The chart test
  asserting it is absent is deliberate, pending a test deployment.
- **`/api` bypasses the Canopy BFF.** The Ingress cannot split on the `Authorization`
  header, so browser calls to `/api` reach Trellis directly. With a jar-mode v0.7.0
  Trellis (auth enforced), those same-origin calls carry only Canopy's session cookie, so
  every UI data call after sign-in gets 401 and the UI shows no data. With a native
  v0.7.0 Trellis (auth ignored, orchard #282 item 3), `/api` is served unauthenticated on
  the public Ingress.
- **Native Trellis ignores the auth toggle.** Orchard #282 item 3: the v0.7.0 native
  binary serves `/api` unauthenticated despite `ORCHARD_SECURITY_OAUTH2_ENABLED=true`;
  jar mode honours it.
- **First browser sign-in can fail once.** Orchard #281: in standalone mode the first
  authorization-code exchange of a new browser session fails; the second attempt
  succeeds. Not exercised by the kind install (it ran the device flow).
- **Gateway and the issuer.** Gateway v0.7.0 builds its token decoder from
  `<GATEWAY_FENCE_ISSUER_URI>/oauth2/jwks` and validates no `iss` claim, so the
  in-cluster URL works although it differs from `FENCE_ISSUER`. A Gateway release that
  starts validating `iss` would need the public issuer instead.
- **Issuer host must resolve in-cluster.** Canopy fetches
  `<scheme>://<ingress.host>/auth/.well-known/openid-configuration` at startup from
  inside the cluster; orchard-ui #191 adds a separate Fence base URL. Trellis and Gateway
  use the in-cluster Service. Remedies: a CoreDNS hosts entry or rewrite mapping
  `ingress.host` to the ingress controller's Service, or pod `hostAliases` (not exposed
  by the chart). With TLS, Canopy's image must trust the certificate: use a publicly
  trusted certificate, or add the CA to its truststore. Canopy crash-loops until Fence
  answers that request (seen on upgrade; it recovers by itself).
- **Writable paths.** Every container has a read-only root filesystem; only `/tmp` (an
  `emptyDir`) is writable everywhere, plus the Trellis knothole PVC at `/var/lib/orchard`.
  The generator Job has no writable path.
- **Secret file modes.** Mounted Secret files are mode `0444`; a service that insists on
  stricter key-file permissions, such as an SSH host key, may reject them.
- **Generator image.** None is published; it is the owner's to supply.
