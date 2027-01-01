# Orchard on your Mac with Ansible

Runs the full Orchard stack — PostgreSQL, Trellis, Canopy, Fence, Gateway, and
an nginx proxy — on your own Apple Silicon Mac, as your login user, managed by
launchd LaunchAgents (`org.orchard.*`). For a lighter, Postgres-free setup use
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
| QEMU and mkisofs | `brew install qemu cdrtools` |

Then, from `templates/ansible`: `ansible-galaxy collection install -r requirements.yml`.

## Artifacts

The playbook downloads the pinned releases. To run a local build instead, see
"Building from source" in the collection README and add
`-e orchard_artifact_source=local -e local_artifacts_dir=<dir>` to the command below.

## Deploy

```sh
cd templates/ansible
ansible-playbook -i inventory/macos-local.yml \
  collections/ansible_collections/orchard/cde/playbooks/site.yml \
  -e postgres_db_password=… -e trellis_db_password=… \
  -e gateway_oauth2_client_secret=… -e fence_gateway_client_secret=…
```

`gateway_oauth2_client_secret` and `fence_gateway_client_secret` must be the
same value: the Gateway authenticates to Fence with it. Likewise
`postgres_db_password` and `trellis_db_password` must match: the first sets the
database role's password, the second is what Trellis connects with.

Ports 8000 (proxy), 3000 (Canopy), 8080 (Trellis), 7779 (Fence), 8081 and 2222
(Gateway) must be free. Run from a logged-in GUI session on the Mac itself: the
agents load into the `gui/<uid>` launchd domain, which does not exist over a
plain SSH login.

**Network exposure:** the proxy and backend ports listen on loopback only, but
Gateway SSH (`:2222`) and the SSH forward of each QEMU grove listen on all
interfaces. Without Google credentials Fence runs the `standalone` profile,
where every request is authenticated as `dev@localhost`. Use only on trusted
networks or behind the macOS firewall, and set `fence_google_client_id` /
`fence_google_client_secret` for real authentication.

Browsers on other machines cannot connect by default: a non-localhost
`orchard_public_origin` also needs `-e '{"proxy_listen_hosts": []}'` (use this
JSON form; `proxy_listen_hosts=[]` produces a broken nginx config). The override
reopens only the proxy, not the backend ports, and remote sign-in is untested.

Open <http://localhost:8000>: Canopy redirects to Fence at
`http://localhost:8000/auth`, which in standalone mode signs you in as
`dev@localhost` and returns you to the UI. The first sign-in of a browser session
may land on `/signin?error` once (orchard #281); reload. Sign-in uses
the origin `http://localhost:8000`, so open that address rather than `127.0.0.1`.
Files live in `~/Library/Orchard`, logs in
`~/Library/Orchard/logs/<service>.log`, agents in
`~/Library/LaunchAgents/org.orchard.<service>.plist` (mode 0600 — they hold
the service secrets). `launchctl print gui/$(id -u)/org.orchard.trellis` shows
a service's state. nginx writes `proxy-error.log` and `proxy-access.log` in the
same logs directory.

Agents start at every login (`RunAtLoad`). Stop one without removing anything
with `launchctl bootout gui/$(id -u)/org.orchard.<service>`.

Earlier installs used `dev.orchard.<service>` labels. Re-running the playbook
stops those agents and deletes their plists before it installs the
`org.orchard.*` ones, so the two sets never run side by side. If you remove
the stack with `cleanup.yml`, it clears both sets.

## Remove

```sh
ansible-playbook -i inventory/macos-local.yml \
  collections/ansible_collections/orchard/cde/playbooks/cleanup.yml
```

Unloads and deletes the agents, drops the `orchard` database and role, and
removes `~/Library/Orchard`. Homebrew packages and services are left alone.
