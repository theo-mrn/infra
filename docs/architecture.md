# Architecture

## Nœuds

| Nœud | Fournisseur | Ressources | Rôle |
|---|---|---|---|
| master | Hostinger KVM 2 (DC 15) | 2 vCPU, 8 Go | k3s server (control-plane, non tainté) |
| worker | Hostinger KVM 2 (DC 15) | 2 vCPU, 8 Go | agent |
| worker2 | Hostinger KVM 2 (DC 25, Düsseldorf) | 2 vCPU, 8 Go | agent |
| sgp1, sgp2 | OVH VPS (Singapour) | 6 vCPU, 12 Go | agents, taint `infra.afflair.app/region=ap-sg:NoSchedule` |

Ubuntu 26.04, k3s v1.37.2. Singapour est à ~160 ms de l'Europe : rien n'y tourne sans
toleration explicite, VTT et ses bases restent en Europe.

## Couches

```
Terraform (terraform/)
  VPS Hostinger / OVH        importés, jamais créés ni résiliés (prevent_destroy)
  NetBird                    groupes, setup key, politique d'accès
  par nœud (k3s-node)        bootstrap → netbird → system → k3s
ArgoCD (module argocd)       chart Helm, deploy key, Application racine (liste dans main.tf)
  briques                    sealed-secrets, cert-manager, CNPG + barman, Traefik,
                             cloudflared, CrowdSec, Kourrier, Kyverno, CRD Prometheus
  VTT (VTT-DD)               app-of-apps vtt : 13 services prod, base, NATS, Valkey
```

L'Application racine est créée par Terraform et ne lit que les fichiers listés dans
`terraform/main.tf`. Le `root.yml` d'argocd_registry n'est **pas** appliqué : il redéploierait
toutes les Applications de l'ancien cluster.

## Réseau

| Flux | Chemin |
|---|---|
| Trafic web public | Cloudflare → tunnel cloudflared (connexion sortante) → Traefik (entrée `tunnel`, service `traefik-internal`) → services |
| Administration (SSH, API k3s) | NetBird uniquement, groupe `admins` → `k3s-nodes`, TCP 22 et 6443 |
| Entre nœuds | IP publiques, chiffré par flannel `wireguard-native` (UDP 51820) |

Aucun port TCP public. Traefik est en `ClusterIP` : pas de 80/443, de NodePort ni de sonde de
santé sur les nœuds (ces ports Kubernetes passent avant ufw). Firewall (ufw) : 51830/udp
(NetBird) public ; 22 et 6443 depuis le réseau NetBird (`100.111.0.0/16`) ; tout le reste
réservé aux IP des nœuds et aux réseaux pods/services.

## Sécurité des nœuds

- Compte `ubuntu` seul (clés de `terraform/ssh_keys/`), root et mots de passe refusés
- Durcissement CIS : paramètres noyau + `protect-kernel-defaults`, SSH restreint, protocoles
  réseau inutiles et core dumps désactivés, umask 027
- k3s : secrets chiffrés au repos, réservations mémoire kubelet (incident de saturation du
  master du 2026-10-10)
- Correctifs : paquets mis à jour au provisionnement (`system`), puis chaque jour par
  unattended-upgrades. kured (argocd_registry) redémarre les nœuds qui le demandent, un à la
  fois, vidés d'abord, entre 3 h et 6 h (Paris). Un nœud qui ne se vide pas en 15 min n'est pas
  redémarré. Redémarrer master coupe l'API et Traefik quelques minutes.

## Données et sauvegardes

- Volumes : `local-path` (disque du nœud). Un volume est perdu avec son nœud.
- Base VTT prod (CNPG) : archivage continu (WAL) et sauvegarde quotidienne vers Cloudflare R2,
  dump logique chiffré quotidien dans un second bucket R2.
- Clés sealed-secrets : export chiffré (`tools/export-sealed-keys.sh`), copie sur iCloud.
- State Terraform : S3 (Paris), versionné, chiffré, verrouillé.

## Particularités d'Ubuntu 26.04

- **AppArmor 5** : le profil par défaut de containerd refuse certains signaux entre processus
  d'un même conteneur (PostgreSQL ne démarre pas). Profil corrigé posé par `system`
  (`terraform/modules/k3s-node/templates/apparmor-cri-containerd`).
- **rsync 3.5.0** se bloque sur le noyau 7.0 : l'image CrowdSec v1.8 ne démarre pas sans le
  préremplissage de `/etc/crowdsec` (argocd_registry, Application crowdsec).
