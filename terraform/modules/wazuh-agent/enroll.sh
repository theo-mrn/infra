#!/usr/bin/env bash
# Usage : enroll.sh user@host nom-agent adresse-manager
# Installe l'agent, et l'enrôle s'il n'a pas encore de clé. Le jeton (15 min, un seul usage) va
# du manager au nœud par des tubes : ni affiché, ni écrit ici, ni gardé dans le state.
set -euo pipefail
target=$1
name=$2
manager=$3
install="sudo bash /home/ubuntu/wazuh-agent.sh"

if ssh $SSH_OPTS "$target" sudo test -s /var/ossec/etc/client.keys; then
  ssh $SSH_OPTS "$target" "$install" </dev/null
else
  kubectl --context theomorin -n wazuh exec wazuh-manager-0 -c manager -- \
    /var/wazuh-manager/bin/wazuh-manager-authd --create-enrollment-token \
    --address "$manager" --ttl 15m --max-uses 1 --embed-ca --description "terraform $name" |
    ssh $SSH_OPTS "$target" "$install"
fi
