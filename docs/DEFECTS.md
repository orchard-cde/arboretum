# Defects

| # | Symptom | Root cause | Location | Severity |
|---|---|---|---|---|
| 1 | Gateway release install 404s | orchard v0.5.0 publishes no `gateway-0.5.0.jar` | `templates/ansible/collections/ansible_collections/orchard/cde/roles/gateway/tasks/linux.yml` (Download Gateway JAR) | High — default `site.yml` fails |
| 2 | New local Gateway jar does not restart the service on Linux | "Copy locally built Gateway JAR" has no `notify: restart orchard-gateway` | same file | Low |
| 3 | Collection README prerequisites list "Root or sudo access" twice; Variables table header has an extra column | doc typo | `templates/ansible/collections/ansible_collections/orchard/cde/README.md` | Trivial |
| 4 | `fence_redirect_uri` defaults to `:3000/callback` while the public origin is the proxy (`:80` Linux, `:8000` macOS) | default predates the single-origin proxy | `roles/fence/defaults/main.yml` | Medium — verify against Canopy's callback flow |
| 5 | `ansible-playbook <play>.yml --tags <role>` fails with undefined facts | each playbook's "Gather facts" pre-task is untagged, so `--tags` skips it | `templates/ansible/collections/ansible_collections/orchard/cde/playbooks/{trellis,canopy,fence,gateway,proxy}.yml` | Medium — `--skip-tags` works; fix by tagging the setup task `always` |
