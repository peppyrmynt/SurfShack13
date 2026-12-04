#!/usr/bin/env bash
set -euo pipefail

source /etc/os-release
if [[ "$ID" != "ubuntu" ]]; then
  echo "This installer requires an Ubuntu CI runner." >&2
  exit 1
fi

sudo dpkg --add-architecture i386

# Use official HTTPS repositories for this install only. Runner-provided Azure
# HTTP mirrors can hang while fetching newly enabled i386 package indexes.
apt_sources=$(mktemp --suffix=.list)
trap 'rm -f -- "$apt_sources"' EXIT
chmod 644 "$apt_sources"
cat > "$apt_sources" <<EOF
deb [arch=amd64,i386] https://archive.ubuntu.com/ubuntu ${VERSION_CODENAME:?} main restricted universe multiverse
deb [arch=amd64,i386] https://archive.ubuntu.com/ubuntu ${VERSION_CODENAME}-updates main restricted universe multiverse
deb [arch=amd64,i386] https://security.ubuntu.com/ubuntu ${VERSION_CODENAME}-security main restricted universe multiverse
EOF

apt_options=(
  -o "Dir::Etc::sourcelist=$apt_sources"
  -o "Dir::Etc::sourceparts=-"
  -o "Acquire::Retries=3"
  -o "Acquire::http::Timeout=30"
  -o "Acquire::https::Timeout=30"
  -o "APT::Update::Error-Mode=any"
)

sudo apt-get "${apt_options[@]}" update
sudo env DEBIAN_FRONTEND=noninteractive apt-get "${apt_options[@]}" \
  -o APT::Immediate-Configure=false install --yes --no-install-recommends curl:i386
