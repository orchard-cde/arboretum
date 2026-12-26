# Orchard Gateway Deployment Guide

Grove SSH Gateway is an SSH jumphost that relays connections to groves. It authenticates to Fence using OAuth2 client credentials and proxies SSH traffic to seedlings via Trellis's orchestration API.

## Prerequisites

### Ansible Inventory

The playbook deploys Gateway to hosts in the `[gateway]` group. Ensure your Ansible inventory includes this group:

```ini
[gateway]
your-orchard-host
```

If you're deploying all services to a single host, you can configure it in multiple groups:

```ini
[trellis]
your-orchard-host

[canopy]
your-orchard-host

[fence]
your-orchard-host

[gateway]
your-orchard-host

[proxy]
your-orchard-host
```

## Configuration

### OAuth2 Secret

The Gateway requires `GATEWAY_OAUTH2_CLIENT_SECRET` to authenticate to Fence. This must match the secret configured in Fence during Fence deployment (via the `fence_gateway_client_secret` Ansible variable).

Provide the secret to the playbook via the `gateway_oauth2_client_secret` Ansible variable. The playbook will validate this variable and fail early if it's missing.

### Network Ports

- **Port 2222 (SSH):** Exposed to the network for cultivator SSH access. Ensure firewall rules allow inbound connections. Configure security groups / ufw / firewalld as needed.
- **Port 8081 (Admin):** Used internally for health checks. The role sets no bind
  address for it, so expect it to listen on every interface on Linux: block it at
  the firewall. See the collection README for the other backend ports.

## Deployment

Gateway is deployed via the Ansible playbook in the arboretum templates collection. It runs as a systemd service alongside Trellis, Canopy, and Fence.

```bash
ansible-playbook templates/ansible/collections/ansible_collections/orchard/cde/playbooks/site.yml \
  -e orchard_public_origin=http://your-orchard-host
```

`orchard_public_origin` is required for any browser not on the host itself; see
the collection README's Quick start for why.

The playbook will:
1. Create the gateway directory (`/opt/orchard/gateway`)
2. Download the Gateway JAR from the Orchard release
3. Generate an SSH host key (if not present)
4. Deploy the environment file and systemd unit
5. Start the Gateway service
6. Verify the health endpoint responds

## SSH Host Key Verification

On first SSH connection to the gateway, you'll see a host key fingerprint prompt:

```bash
The authenticity of host '[hostname]:2222 ([IP]:2222)' can't be established.
ED25519 key fingerprint is SHA256:...
Are you sure you want to continue connecting (yes/no)?
```

To retrieve the host key fingerprint for verification:

```bash
ssh-keygen -l -f /opt/orchard/gateway/gateway-host-key
```

Pin this fingerprint in your SSH config or known_hosts to avoid repeated prompts.

## Manual SSH Connection (Testing)

Once Gateway is running and Fence has issued credentials, test SSH access:

```bash
ssh -p 2222 cultivator@<deployment-host>
```

Replace `<deployment-host>` with your deployment hostname or IP. This requires that you have uploaded your SSH public key to the grove via the Trellis API.

## Health Check

Verify Gateway is running and healthy:

```bash
curl http://localhost:8081/actuator/health
```

Expected response: `{"status":"UP"}` (or more detailed component health).

## Troubleshooting

**Gateway service fails to start:**
- Check systemd logs: `journalctl -u orchard-gateway -n 50`
- Verify Fence is running and accessible: `curl http://localhost:7779/actuator/health`
- Verify Trellis is running: `curl http://localhost:8080/actuator/health`

**SSH connection refused on port 2222:**
- Verify the service is running: `systemctl status orchard-gateway`
- Check firewall rules allow port 2222 inbound
- Verify the host key was generated: `ls -l /opt/orchard/gateway/gateway-host-key`

**SSH connection times out:**
- Check network connectivity to the deployment host
- Verify port 2222 is not blocked by intermediate firewalls
- Check that the internal SSH key (`/opt/orchard/.ssh/orchard_ed25519`) is readable by the orchard user

## Limitations

Automatic SSH routing via VSCode Remote-SSH or Canopy is pending upstream Orchard integration. For now, Gateway is available for manual SSH access and testing. Direct seedling SSH (via Trellis-provided SSH config) continues to work.
