#!/bin/bash
# Installs apt_installable.sh + its systemd timer onto this host.
# Deploy pattern:
#   on n100d:   bash ./install.sh
#   on remote:  scp -r . <host>:/tmp/node-exporter-collectors && ssh <host> 'cd /tmp/node-exporter-collectors && bash install.sh'
set -e

DIR="$(cd "$(dirname "$0")" && pwd)"

sudo install -m 0755 "$DIR/apt_installable.sh"      /usr/local/sbin/apt_installable.sh
sudo install -m 0644 "$DIR/apt_installable.service" /etc/systemd/system/apt_installable.service
sudo install -m 0644 "$DIR/apt_installable.timer"   /etc/systemd/system/apt_installable.timer

sudo systemctl daemon-reload
sudo systemctl enable --now apt_installable.timer
# Run once right away so the metric appears without waiting for the first tick.
sudo systemctl start apt_installable.service
