#!/usr/bin/env bash
set -euo pipefail

if [[ "$EUID" -ne 0 ]]; then
	echo "Run this script with sudo/root on the Hetzner VM." >&2
	exit 1
fi

if [[ "$#" -ne 2 ]]; then
	echo "Usage: bootstrap_hetzner.sh <deploy-user> <ssh-ed25519-public-key-file>" >&2
	exit 2
fi

deploy_user="$1"
deploy_public_key_file="$2"
script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

if [[ ! "$deploy_user" =~ ^[a-z_][a-z0-9_-]*[$]?$ ]]; then
	echo "Invalid Linux username: $deploy_user" >&2
	exit 2
fi

if [[ ! -r "$deploy_public_key_file" ]]; then
	echo "Cannot read public key file: $deploy_public_key_file" >&2
	exit 2
fi

IFS= read -r deploy_public_key < "$deploy_public_key_file"
if [[ "$deploy_public_key" != ssh-ed25519\ * ]]; then
	echo "Expected an ssh-ed25519 public key." >&2
	exit 2
fi

if ! id "$deploy_user" >/dev/null 2>&1; then
	useradd --create-home --user-group --shell /bin/bash "$deploy_user"
fi

deploy_home="$(getent passwd "$deploy_user" | cut -d: -f6)"
install -d -m 700 -o "$deploy_user" -g "$deploy_user" "$deploy_home/.ssh"
printf '%s\n' "$deploy_public_key" > "$deploy_home/.ssh/authorized_keys"
chown "$deploy_user:$deploy_user" "$deploy_home/.ssh/authorized_keys"
chmod 600 "$deploy_home/.ssh/authorized_keys"

install -d -m 755 -o "$deploy_user" -g "$deploy_user" \
	"$deploy_home/abyss-server/releases" \
	"$deploy_home/.config/systemd/user"
install -m 644 "$script_dir/abyss-server.service" \
	"$deploy_home/.config/systemd/user/abyss-server.service"
chown "$deploy_user:$deploy_user" \
	"$deploy_home/.config/systemd/user/abyss-server.service"

loginctl enable-linger "$deploy_user"
echo "Created $deploy_user and installed the user service."
echo "After deployment, the workflow will enable and start abyss-server.service."
