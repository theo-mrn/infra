# Architecture

## Nœuds

| Nœud | Fournisseur | Ressources | Rôle |
|---|---|---|---|
| master | Hostinger KVM 2 (DC 15) | 2 vCPU, 8 Go | k3s server (control-plane, taint `node-role.kubernetes.io/control-plane:PreferNoSchedule`) |
| worker | Hostinger KVM 2 (DC 15) | 2 vCPU, 8 Go | agent |
| worker2 | Hostinger KVM 2 (DC 25, Düsseldorf) | 2 vCPU, 8 Go | agent |
| sgp1, sgp2 | OVH VPS (Singapour) | 6 vCPU, 12 Go | agents, taint `infra.theomorin.com/region=ap-sg:NoSchedule` |
| gcp-us | GCP Always Free (`us-east1-b`, `e2-micro`) | 2 vCPU (partagés), 1 Go (+ 2 Go swap), 30 Go `pd-standard` | hors-cluster : `https://gatus.cluster.theomorin.com` (DNS privé NetBird + TLS natif Gatus via `lego` DNS-01 + proxy CORS `gatus-proxy`) + exit node US (`vpn-exit-us`) |
| oci-paris | OCI Always Free (`eu-paris-1`, `VM.Standard.A1.Flex`) | 4 OCPU ARM64, 24 Go, 100 Go | agent k3s (`v1.37.2+k3s1`, NAT 1:1 `flannel-external-ip`), sans taint (multi-arch par défaut ; workloads `amd64`-only épinglés via `kubernetes.io/arch: amd64`), `ssh oci-paris`, zéro port TCP public |

Ubuntu 26.04, k3s v1.37.2. Singapour est à ~160 ms de l'Europe : rien n'y tourne sans
toleration explicite, VTT et ses bases restent en Europe.

## Couches

```
Terraform (terraform/)
  VPS Hostinger / OVH        importés, jamais créés ni résiliés (prevent_destroy)
  NetBird                    groupes, setup key, politique d'accès
  par nœud (k3s-node)        bootstrap → netbird → system → k3s
  NetBird (suite)            Network k3s (relais : pods netbird-router), DNS cluster.local et
                             cluster.theomorin.com → CoreDNS
ArgoCD (module argocd)       chart Helm, deploy key, Application racine (liste dans main.tf),
                             UI interne, SSO Pocket ID
  briques                    sealed-secrets, cert-manager, CNPG + barman, Traefik,
                             cloudflared, CrowdSec, Kourrier, Kyverno, CRD Prometheus,
                             CoreDNS (noms internes), Pocket ID, oauth2-proxy
  VTT (VTT-DD)               app-of-apps vtt : 13 services prod, base, NATS, Valkey
```

L'Application racine est créée par Terraform et ne lit que les fichiers listés dans
`terraform/main.tf` : un fichier ajouté dans `argocd/apps/` d'argocd_registry n'est déployé
qu'une fois ajouté à cette liste.

## Réseau

| Flux | Chemin |
|---|---|
| Trafic web public | Cloudflare → tunnel cloudflared (connexion sortante) → Traefik (entrée `tunnel`, service `traefik-internal`) → services |
| Administration (SSH, API k3s) | NetBird uniquement, groupe `admins` → `k3s-nodes`, TCP 22 et 6443 |
| Outils internes (`*.cluster.theomorin.com`) | NetBird `admins` → pods relais `netbird/netbird-router` → Traefik, entrée `websecure` (443) → services |
| Services du cluster (bases…) | NetBird `admins` → pods relais `netbird/netbird-router` → Service ClusterIP, ports de `service_ports` (`terraform/main.tf`) |
| Exit node VPN perso | NetBird `admins` → pod `netbird/netbird-exit` (sur worker2) → Internet (voir plus bas) |
| Entre nœuds | IP publiques, chiffré par flannel `wireguard-native` (UDP 51820) |

Aucun port TCP public. Traefik est en `ClusterIP` : pas de 80/443, de NodePort ni de sonde de
santé sur les nœuds (ces ports Kubernetes passent avant ufw). Firewall (ufw) : 51830/udp
(NetBird) public ; 22 et 6443 depuis le réseau NetBird (`100.111.0.0/16`) ; tout entre les IP
des nœuds ; depuis les pods, seulement 6443 (API) et 10250 (kubelet, metrics-server).

## Accès interne et authentification

**Réseau.** Le Network NetBird `k3s` publie les réseaux des Services (`10.43.0.0/16`) et des
pods (`10.42.0.0/16`) aux `admins`, relayés (masquerade) par 2 pods `netbird/netbird-router`
(module Terraform `netbird-pods`, groupe NetBird `k3s-routers`, Europe, un par nœud). Les pods
aussi : sur le relais, kube-proxy réécrit l'IP du Service en IP de pod avant le filtre NetBird,
qui ne voit donc que la seconde.

**Aucun rôle de routage NetBird sur les nœuds.** Sur une machine qui route pour NetBird (relais
ou exit node), NetBird marque les nouvelles connexions avec `0x1bd22`, qui contient le bit
`0x10000` (« autorisé » pour les NetworkPolicies de k3s) et le bit `0x2000` (masquerade du CNI
portmap) : sur un nœud, les NetworkPolicies ne s'appliquaient plus au trafic venu d'un autre
nœud, et toute source devenait `10.42.0.1`. Dans un pod, ces marques restent dans son espace
réseau. Ne jamais redonner à un nœud un rôle de relais ou d'exit node. Les ports autorisés (`service_ports`) sont ceux **des conteneurs**,
pas des Services (un Service 80 → conteneur 8080 : ouvrir 8080). Aujourd'hui : 5432 (Postgres)
et 443 (Traefik `websecure`, qui sert tous les outils internes).

**Noms.** Le client NetBird des `admins` envoie `cluster.local` et `cluster.theomorin.com` à
CoreDNS (`10.43.0.10`). CoreDNS résout tout `*.cluster.theomorin.com` vers Traefik (ConfigMap
`coredns-custom`, argocd_registry), pour les `admins` comme pour les pods. Ces noms ne
doivent pas exister dans le DNS public.

**Entrée.** Traefik `websecure` n'est joignable que depuis le cluster et NetBird ; le public
arrive par l'entrée `tunnel`. Une app branchée sur `websecure` est donc interne. La
NetworkPolicy `traefik/traefik` décide qui joint Traefik : `cloudflared` sur `tunnel` (9443) ;
les pods relais NetBird, ArgoCD, oauth2-proxy et Wazuh (qui appellent Pocket ID) sur `websecure` (443).
Aucun autre pod. Le middleware `traefik/private-only` (réseau des pods seulement, 404 sinon)
est une seconde barrière si `websecure` était un jour exposée.

**Certificats.** Un certificat joker Let's Encrypt `*.cluster.theomorin.com`
(`traefik/cluster-wildcard.yml`), certificat par défaut de Traefik (`TLSStore default`) :
reconnu par tous les appareils, rien à installer, et une route n'a pas à déclarer de
certificat. Émis par le ClusterIssuer `letsencrypt-dns`, validation DNS-01 chez Cloudflare (jeton
limité à la zone `theomorin.com`, scellé dans `cert-manager/sealed-cloudflare-token.yml`) :
aucun service n'est exposé pour la validation. Renouvelé seul par cert-manager.
La réécriture CoreDNS ne prend qu'un niveau de nom sans tiret bas, pour que
`_acme-challenge.cluster.theomorin.com` parte vers le DNS public pendant la validation.
L'autorité interne `internal-ca` ne sert plus qu'aux échanges internes (tunnel Cloudflare →
Traefik, CrowdSec).

**Identité.** Pocket ID (`https://auth.cluster.theomorin.com`, namespace `auth`, base CNPG
`auth-pg`) : fournisseur OIDC, connexion par passkey uniquement, groupe `admins`.
- Apps avec OIDC (ArgoCD, Grafana, Wazuh…) : un client Pocket ID par app, en client confidentiel.
  L'app joint l'émetteur par son nom (CoreDNS → Traefik), avec un certificat public. ArgoCD : groupe
  `admins` → `role:admin`, aucun droit par défaut, compte local désactivé.
- Apps sans login : middleware Traefik `auth/sso` (oauth2-proxy, client Pocket ID `SSO`),
  cookie partagé sur `.cluster.theomorin.com` (24 h), identité transmise dans
  `X-Auth-Request-*`. Retour de connexion sur `sso.cluster.theomorin.com`.

**Ajouter un outil interne** : un Ingress (ou IngressRoute) sur `websecure`, middlewares
`traefik-private-only` puis `auth-sso` (sauf app en OIDC), hôte `<app>.cluster.theomorin.com`.
Ni certificat, ni DNS, ni port NetBird à ajouter. Si l'app doit appeler un outil interne
depuis son pod (comme ArgoCD avec Pocket ID), l'ajouter à la NetworkPolicy `traefik`.

**Pièges.**
- Un client Pocket ID « restreint aux groupes » sans groupe autorisé refuse tout le monde.
- oauth2-proxy refuse un email non vérifié : le marquer vérifié dans Pocket ID.
- Les passkeys sont liées au domaine de Pocket ID : changer `APP_URL` les rend inutilisables.
  Se reconnecter avec un lien à usage unique
  (`kubectl -n auth exec deploy/pocket-id -- /app/pocket-id one-time-access-token <utilisateur>`),
  puis enregistrer une nouvelle passkey.
- Un pod joint par les admins voit l'IP d'un pod `netbird-router` : pour ouvrir un service aux
  admins dans une NetworkPolicy, autoriser ces pods (`namespace netbird`,
  `app.kubernetes.io/name: netbird-router`).

## Exit node VPN (usage personnel)

Le pod `netbird/netbird-exit` (module `netbird-pods`, épinglé sur worker2 : le trafic sort
avec l'IP publique de Düsseldorf) sert de sortie Internet aux appareils `admins` qui l'activent.
La route `0.0.0.0/0` (`vpn-exit`) et sa politique sont réglées dans la console NetBird, hors
Terraform, sur le groupe `vpn-exit-peers` (créé par Terraform) ; la politique doit avoir ce groupe
parmi ses destinations, sinon la route n'est pas proposée aux clients. La route autorise **tout**
aux `admins` sur ce pair : sa NetworkPolicy `netbird-exit` ne lui laisse qu'Internet (ni
réseaux privés, ni `169.254.0.0/16`, ni IP des nœuds), plus le DNS de CoreDNS.

Sur un client : `netbird networks select -a vpn-exit`. Sans `-a`, la sélection **remplace**
les autres routes (k3s-services, k3s-pods).

## NetworkPolicies

Toutes appliquées par le contrôleur de k3s, y compris entre nœuds (voir plus haut : aucun rôle de
routage NetBird sur les nœuds).

| Namespace | Qui peut entrer |
|---|---|
| `traefik` | `tunnel` (9443) ← cloudflared ; `websecure` (443) ← relais NetBird, argocd-server, oauth2-proxy, indexer et dashboard Wazuh |
| `cloudflared` | rien ; sortie : DNS, Traefik 9443, Internet 7844/443 |
| `argocd` | argocd-server ← Traefik (8080) ; autres composants : policies du chart |
| `auth` | Pocket ID, oauth2-proxy ← Traefik |
| `crowdsec` | LAPI ← agents, AppSec, Traefik ; AppSec ← Traefik ; agents : rien |
| `kourrier` | API ← `vtt-prod` ; Redis ← Kourrier |
| `data` | refus par défaut ; Postgres et pooler ← `vtt-prod`, `data`, relais NetBird ; statut (8000) ← cnpg-system |
| `netbird` | exit node : sortie Internet seulement |
| `vtt-prod`, `messaging` | policies de VTT-DD |

Un pod tout neuf est refusé pendant environ 1 s, le temps que k3s l'ajoute à ses listes : une
connexion lancée à la seconde où le pod démarre peut échouer une fois. Pour ouvrir un service
aux admins NetBird : autoriser `namespace netbird`, `app.kubernetes.io/name: netbird-router`.

## CrowdSec

- Middleware `crowdsec/crowdsec-appsec` sur les deux routes publiques (`app`, `api.yner.fr`) :
  bouncer en mode stream (décisions de la LAPI) et AppSec (WAF). Pas sur les outils internes.
- **Fail-open assumé** (2026-12-01) : si la LAPI ou l'AppSec est injoignable, Traefik laisse
  passer (`updateMaxFailure: -1`, `crowdsecAppsec*Block: false`). CrowdSec est une couche en
  plus : sa panne ne doit pas couper le site ; ufw, le tunnel et les NetworkPolicies restent.
- Chaque pod qui redémarre se réenregistre sous sa nouvelle IP : les anciennes machines restent
  dans la liste (`cscli machines list`), à supprimer à la main. Les bouncers `traefik_bouncer@<ip>`
  sont créés automatiquement depuis `traefik_bouncer` et ne se suppriment pas un par un ; ne
  jamais supprimer `traefik_bouncer`, qui porte la clé de tous les Traefik.

## Sécurité des nœuds

- Compte `ubuntu` seul (clés de `terraform/ssh_keys/`), root et mots de passe refusés
- Durcissement CIS : paramètres noyau + `protect-kernel-defaults`, SSH restreint, protocoles
  réseau inutiles et core dumps désactivés, umask 027
- k3s : secrets chiffrés au repos, réservations mémoire kubelet (incident de saturation du
  master du 2026-10-10)
- Correctifs : paquets mis à jour au provisionnement (`system`), puis chaque jour par
  unattended-upgrades. kured (argocd_registry) redémarre les nœuds qui le demandent, un à la
  fois, vidés d'abord, entre 3 h et 6 h (Paris). Un nœud qui ne se vide pas en 15 min n'est pas
  redémarré, et bloque les autres : une base CNPG à une seule instance doit avoir `enablePDB: false`. Redémarrer master coupe l'API quelques minutes ; Traefik (2 réplicas sur deux nœuds) continue de servir.

## Données et sauvegardes

- Volumes : `local-path` (disque du nœud). Un volume est perdu avec son nœud.
- Base VTT prod (CNPG) : archivage continu (WAL) et sauvegarde quotidienne vers Cloudflare R2,
  dump logique chiffré quotidien dans un second bucket R2.
- Pocket ID (`auth-pg`) : **pas de sauvegarde, par choix** (un seul utilisateur). En cas de
  perte, tout se recrée ([reprise](disaster-recovery.md#pocket-id-est-perdu)).
- Clés sealed-secrets : export chiffré (`tools/export-sealed-keys.sh`), copie sur iCloud.
- State Terraform : S3 (Paris), versionné, chiffré, verrouillé.

## Particularités d'Ubuntu 26.04

- **AppArmor 5** : le profil par défaut de containerd refuse certains signaux entre processus
  d'un même conteneur (PostgreSQL ne démarre pas). Profil corrigé posé par `system`
  (`terraform/modules/k3s-node/templates/apparmor-cri-containerd`).
- **rsync 3.5.0** se bloque sur le noyau 7.0 : l'image CrowdSec v1.8 ne démarre pas sans le
  préremplissage de `/etc/crowdsec` (argocd_registry, Application crowdsec).
