#!/usr/bin/env bash
# Lance terraform avec les identifiants du Trousseau macOS (jamais sur disque).
set -euo pipefail
kc() { security find-generic-password -s "$1" -w; }
export HOSTINGER_API_TOKEN="$(kc hostinger-api-token)"
export OVH_APPLICATION_KEY="$(kc ovh-application-key)"
export OVH_APPLICATION_SECRET="$(kc ovh-application-secret)"
export OVH_CONSUMER_KEY="$(kc ovh-consumer-key)"
export NB_PAT="$(kc netbird-pat)"
export GITHUB_TOKEN="$(gh auth token)"
# Secret du client OIDC ArgoCD dans Pocket ID
export TF_VAR_argocd_oidc_client_secret="$(kc pocket-id-argocd-client-secret)"
# Webhook Discord partagé avec watchdog (alertes Gatus sur gcp-us)
export TF_VAR_discord_webhook_url="$(kc wazuh-discord-url)"
# Jeton Cloudflare DNS-01 (certificat TLS de Gatus sur gcp-us)
export TF_VAR_cloudflare_dns_token="$(kc cloudflare-dns-theomorin-token)"
# State S3 : utilisateur IAM dédié terraform-state (pas le profil AWS par défaut)
unset AWS_PROFILE
export AWS_ACCESS_KEY_ID="$(kc aws-tfstate-access-key)"
export AWS_SECRET_ACCESS_KEY="$(kc aws-tfstate-secret-key)"
cd "$(dirname "$0")"
exec terraform "$@"
