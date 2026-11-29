# infra

Infrastructure du cluster k3s : 5 VPS (3 Hostinger, 2 OVH à Singapour), décrits et configurés
par Terraform, du VPS jusqu'à k3s.

| Dossier | Contenu |
|---|---|
| [`terraform/`](terraform/) | VPS, réseau NetBird, base système des nœuds, k3s ([README](terraform/README.md)) |
| [`docs/`](docs/) | [architecture](docs/architecture.md), [reprise après sinistre](docs/disaster-recovery.md) |
| [`tools/`](tools/) | sauvegarde chiffrée des clés sealed-secrets, config kftray |

Ce qui tourne dans le cluster est décrit ailleurs : les Applications ArgoCD dans
`theo-mrn/argocd_registry` (privé), l'application VTT dans `theo-mrn/VTT-DD`.

## Démarrage rapide

Prérequis : `terraform`, `kubectl`, le client NetBird connecté, les identifiants dans le
Trousseau macOS (liste dans [terraform/README.md](terraform/README.md)).

```bash
cd terraform && ./tf.sh plan          # état de l'infra
kubectl --context afflair get nodes   # le cluster, par NetBird
ssh master                            # un nœud, par NetBird (alias de terraform/ssh_config)
```

SSH et l'API k3s ne sont joignables que par NetBird. Aucun port TCP public : le trafic web
arrive par le tunnel Cloudflare.
