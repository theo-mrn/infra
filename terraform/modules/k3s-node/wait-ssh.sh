#!/usr/bin/env bash
# Usage : wait-ssh.sh user@host [epoch]
# Attend que l'hôte réponde en SSH avec sudo, et qu'il ait démarré après epoch
# (c'est-à-dire sur l'OS réinstallé).
set -u
target=$1
since=$((${2:-0} - 30))

for _ in $(seq 90); do
  if ssh $SSH_OPTS "$target" "test \$(awk '/^btime/ {print \$2}' /proc/stat) -ge $since && sudo -n true"; then
    ssh $SSH_OPTS "$target" 'command -v cloud-init >/dev/null && sudo cloud-init status --wait >/dev/null; true'
    exit 0
  fi
  echo "$target : en attente..."
  sleep 20
done

echo "$target : injoignable après 30 min" >&2
exit 1
