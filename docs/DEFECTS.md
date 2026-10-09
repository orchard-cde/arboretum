# Defects

| # | Symptom | Root cause | Location | Severity |
|---|---|---|---|---|
| 1 | Gateway release install 404s | orchard v0.5.0 publishes no `gateway-0.5.0.jar` | `templates/ansible/collections/ansible_collections/orchard/cde/roles/gateway/tasks/linux.yml` (Download Gateway JAR) | High — default `site.yml` fails |
| 2 | New local Gateway jar does not restart the service on Linux | "Copy locally built Gateway JAR" has no `notify: restart orchard-gateway` | same file | Low |
| 3 | Collection README prerequisites list "Root or sudo access" twice; Variables table header has an extra column | doc typo | `templates/ansible/collections/ansible_collections/orchard/cde/README.md` | Trivial |
| 4 | `fence_redirect_uri` defaults to `:3000/callback` while the public origin is the proxy (`:80` Linux, `:8000` macOS) | default predates the single-origin proxy | `templates/ansible/collections/ansible_collections/orchard/cde/roles/fence/defaults/main.yml` | Medium — verify against Canopy's callback flow |
| 5 | On macOS the proxy (`:8000`), Gateway (`:2222`) and backend ports accept connections from the network; with no Google credentials Fence's `standalone` profile authenticates every request as `dev@localhost` | nginx vhost and Spring Boot default to binding all interfaces; bindings not overridden | `roles/proxy/templates/`, `roles/{trellis,canopy,fence,gateway}/templates/` (macOS plists) | Medium — documented in `guides/ansible-macos-local.md`; use trusted networks / macOS firewall |
| 6 | Linux `cleanup.yml` removes `orchard_home` with no path guard (e.g. `-e orchard_home=/` is honored) | pre-existing; Linux plays unchanged by the macOS branch | `templates/ansible/collections/ansible_collections/orchard/cde/playbooks/cleanup.yml` (Linux removal task) | Low-Medium |
