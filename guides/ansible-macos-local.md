# Orchard on your Mac with Ansible

Runs the full Orchard stack — PostgreSQL, Trellis, Canopy, Fence, Gateway, and
an nginx proxy — on your own Apple Silicon Mac, as your login user, managed by
launchd LaunchAgents (`dev.orchard.*`). For a lighter, Postgres-free setup use
`trowel dev-server` from the orchard repo instead; the two cannot run at the
same time (both use port 8081).

## Prerequisites

The playbook checks these and stops with an install hint if one is missing.

| Need | Install |
|---|---|
| Ansible with psycopg2 | `uv tool install 'ansible-core>=2.16' --with psycopg2-binary` |
| JDK 25 | `brew install --cask temurin@25` or `sdk install java <25.x-tem>` (find it with `sdk list java \| grep -- -tem`; sdkman: export `JAVA_HOME` or pass `-e orchard_java_bin=…/bin/java`) |
| PostgreSQL, running | `brew install postgresql@17 && brew services start postgresql@17` |
| nginx | `brew install nginx` (only the binary is used; your Homebrew nginx config is untouched) |
| QEMU | `brew install qemu` |

Then, from `templates/ansible`: `ansible-galaxy collection install -r requirements.yml`.

## Build the artifacts

Trellis has no macOS release, so build it. A plain jar is enough:

```sh
# orchard repo
./gradlew :trellis:bootJar :fence:bootJar :gateway:bootJar
mkdir -p ~/orchard-artifacts
cp "$(ls trellis/build/libs/*.jar | grep -v -- -plain.jar)" ~/orchard-artifacts/orchard-server.jar
cp "$(ls fence/build/libs/*.jar | grep -v -- -plain.jar)" ~/orchard-artifacts/fence.jar
cp "$(ls gateway/build/libs/*.jar | grep -v -- -plain.jar)" ~/orchard-artifacts/gateway.jar

# orchard-ui repo (or download orchard-ui-backend-macos-arm64 from its releases)
./gradlew :backend:nativeCompile
cp backend/build/native/nativeCompile/orchard-ui-backend ~/orchard-artifacts/
```

A native Trellis (`./gradlew :trellis:nativeCompile`, ~11 GB peak RAM) also
works: name it `orchard-server` and the jar is ignored.

## Deploy

```sh
cd templates/ansible
ansible-playbook -i inventory/macos-local.yml \
  collections/ansible_collections/orchard/cde/playbooks/site.yml \
  -e orchard_artifact_source=local -e local_artifacts_dir=$HOME/orchard-artifacts \
  -e postgres_db_password=… -e trellis_db_password=… \
  -e gateway_oauth2_client_secret=… -e fence_gateway_client_secret=…
```

`gateway_oauth2_client_secret` and `fence_gateway_client_secret` must be the
same value: the Gateway authenticates to Fence with it.

Open <http://localhost:8000>. Files live in `~/Library/Orchard`, logs in
`~/Library/Orchard/logs/<service>.log`, agents in
`~/Library/LaunchAgents/dev.orchard.<service>.plist` (mode 0600 — they hold
the service secrets). `launchctl print gui/$(id -u)/dev.orchard.trellis` shows
a service's state.

## Remove

```sh
ansible-playbook -i inventory/macos-local.yml \
  collections/ansible_collections/orchard/cde/playbooks/cleanup.yml
```

Unloads and deletes the agents, drops the `orchard` database and role, and
removes `~/Library/Orchard`. Homebrew packages and services are left alone.
