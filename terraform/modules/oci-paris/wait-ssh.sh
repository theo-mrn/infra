#!/usr/bin/env bash
# Usage : wait-ssh.sh user@host
# Attend que l'hôte réponde en SSH avec sudo sans mot de passe.
set -u
target=$1

for _ in $(seq 60); do
  if ssh $SSH_OPTS "$target" "sudo -n true"; then
    exit 0
  fi
  echo "$target : en attente..."
  sleep 5
done

echo "$target : injoignable après 5 min" >&2
exit 1
