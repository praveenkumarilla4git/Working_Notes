#!/usr/bin/env bash
set -euo pipefail

# Ensure the script runs with root privileges
if [[ "$EUID" -ne 0 ]]; then
  echo "Please run with sudo: sudo bash $0"
  exit 1
fi

# Prompt for the username and validate format
read -r -p "Enter the new username (e.g., kiran or karan): " USERNAME

if [[ -z "$USERNAME" ]]; then
  echo "Error: Username cannot be empty."
  exit 1
fi

if [[ ! "$USERNAME" =~ ^[a-z_][a-z0-9_-]{0,31}$ ]]; then
  echo "Error: Invalid Linux username '$USERNAME'. Use lowercase letters, digits, '_' or '-'."
  exit 1
fi

# Create user if not already present
if id "$USERNAME" &>/dev/null; then
  echo "User '$USERNAME' already exists. Skipping useradd."
else
  useradd -m -s /bin/bash "$USERNAME"
  echo "Created user '$USERNAME' with home '/home/$USERNAME' and shell '/bin/bash'."
fi

# Set password interactively for the user
echo "Set a password for '$USERNAME':"
passwd "$USERNAME"

# Enable SSH password authentication via sshd drop-in config
mkdir -p /etc/ssh/sshd_config.d
cat <<'EOF' > /etc/ssh/sshd_config.d/00-password-auth.conf
PasswordAuthentication yes
EOF

# Keep cloud-init from disabling password auth on future runs if cloud-init exists
if [[ -d /etc/cloud/cloud.cfg.d ]]; then
  cat <<'EOF' > /etc/cloud/cloud.cfg.d/99-enable-ssh-pwauth.cfg
ssh_pwauth: true
EOF
fi

# Validate sshd configuration before reloading
sshd -t

# Reload or restart sshd cleanly
if systemctl is-active --quiet sshd; then
  systemctl reload sshd
elif systemctl is-active --quiet ssh; then
  systemctl reload ssh || systemctl restart ssh
else
  systemctl restart sshd || systemctl restart ssh
fi

# Fetch EC2 public IP (IMDSv2 first, then IMDSv1, then external fallback)
PUBLIC_IP=""
TOKEN=$(curl -s -m 2 -X PUT "http://169.254.169.254/latest/api/token" \
  -H "X-aws-ec2-metadata-token-ttl-seconds: 60" || true)

if [[ -n "$TOKEN" ]]; then
  PUBLIC_IP=$(curl -s -m 2 -H "X-aws-ec2-metadata-token: $TOKEN" \
    "http://169.254.169.254/latest/meta-data/public-ipv4" || true)
fi

if [[ -z "$PUBLIC_IP" ]]; then
  PUBLIC_IP=$(curl -s -m 2 "http://169.254.169.254/latest/meta-data/public-ipv4" || true)
fi

if [[ -z "$PUBLIC_IP" ]]; then
  PUBLIC_IP=$(curl -s -m 3 "https://checkip.amazonaws.com" | tr -d '[:space:]' || true)
fi

echo ""
echo "Done! User '$USERNAME' is ready and SSH password authentication is enabled."
if [[ -n "$PUBLIC_IP" ]]; then
  echo "Public IP: $PUBLIC_IP"
  echo "Open a new terminal and run: ssh ${USERNAME}@${PUBLIC_IP}"
else
  echo "Public IP: <not detected — check AWS Console>"
  echo "Open a new terminal and run: ssh ${USERNAME}@<YOUR_PUBLIC_IP>"
fi