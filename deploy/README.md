# Hetzner Cloud dedicated server

This deployment uses a Hetzner **Cloud Server** with Ubuntu 24.04 x86_64. The server listens for Godot ENet clients on UDP port 2456. Hetzner Cloud servers have no setup fee; dedicated server products are a different offering.

## 1. Create the VM

In Hetzner Cloud Console, create a Cloud Server in a region near your players. Use Ubuntu 24.04 x86_64 and a small shared server with 2 vCPUs and 4 GB RAM for early friend playtests. Review the current price in the Console before creating it.

Attach a Hetzner Cloud Firewall with these inbound rules:

- TCP 22 for SSH deployment and administration.
- UDP 2456 from the IPv4/IPv6 clients who should be able to join (use `0.0.0.0/0` and `::/0` for public friends testing).

The game uses UDP through Godot's ENet transport, so opening TCP 2456 will not make the game reachable. If UFW is enabled inside Ubuntu, allow SSH and UDP 2456 there too.

## 2. Create the deployment SSH key and account

On Windows PowerShell, create a separate key for GitHub Actions:

```powershell
ssh-keygen -t ed25519 -C "abyss-github-actions" -f "$env:USERPROFILE\.ssh\abyss-hetzner-actions"
```

Copy the public key to the VM along with the bootstrap files (use the root SSH key selected when creating the VM):

```powershell
scp .\deploy\bootstrap_hetzner.sh .\deploy\abyss-server.service .\deploy\abyss-hetzner-actions.pub root@SERVER_IP:/tmp/
ssh root@SERVER_IP "bash /tmp/bootstrap_hetzner.sh abyssdeploy /tmp/abyss-hetzner-actions.pub"
```

Replace `SERVER_IP` with the VM's public IPv4 address. The script creates the unprivileged `abyssdeploy` account, installs its SSH public key and service unit, and enables systemd lingering so the game service can keep running across logout and VM reboots. The deployment account has no sudo access.

## 3. Configure GitHub Actions

In the repository, open **Settings → Secrets and variables → Actions**.

Add these repository variables:

- `HETZNER_DEPLOY_ENABLED`: `true`
- `HETZNER_SERVER_HOST`: the VM's public IPv4 address
- `HETZNER_SERVER_USER`: `abyssdeploy`
- `HETZNER_SSH_PORT`: `22` (optional; this is the default)
- `HETZNER_SSH_KNOWN_HOSTS`: output of `ssh-keyscan -H SERVER_IP`; verify the host fingerprint before trusting it

Add this repository secret:

- `HETZNER_SSH_PRIVATE_KEY`: the full contents of `.ssh/abyss-hetzner-actions` (the private key; never commit or paste it into chat)

Keep the existing itch.io secret `BUTLER_API_KEY` and variable `ITCHIO_TARGET` for client publishing. Once the files are pushed to `main`, Actions exports the Linux dedicated server, deploys it, restarts the service, and verifies that UDP 2456 is listening. It also publishes the Windows client with `Connect to server.bat`.

## 4. Connect a client and inspect the server

After the Windows build is published, download and extract it, run the game, then choose **Play** and click the server. Its address is in `MainMenu.SERVERS` (`scripts/ui/main_menu.gd`); change it there if the VM gets another IP.

To join another address and skip the start screen, run `Connect to server.bat` and enter the VM's public IP. The launcher passes `--join=<address> --port=2456` to the client.

To inspect the service from PowerShell:

```powershell
ssh -i "$env:USERPROFILE\.ssh\abyss-hetzner-actions" abyssdeploy@SERVER_IP "systemctl --user status abyss-server.service"
ssh -i "$env:USERPROFILE\.ssh\abyss-hetzner-actions" abyssdeploy@SERVER_IP "journalctl --user -u abyss-server.service -f"
```
