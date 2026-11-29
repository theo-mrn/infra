#!/usr/bin/env bash
# Lance terraform avec les identifiants du Trousseau macOS (jamais sur disque).
set -euo pipefail
kc() { security find-generic-password -s "$1" -w; }
export HOSTINGER_API_TOKEN="$(kc hostinger-api-token)"
export OVH_APPLICATION_KEY="$(kc ovh-application-key)"
export OVH_APPLICATION_SECRET="$(kc ovh-application-secret)"
export OVH_CONSUMER_KEY="$(kc ovh-consumer-key)"
export NB_PAT="$(kc netbird-pat)"
cd "$(dirname "$0")"
exec terraform "$@"
