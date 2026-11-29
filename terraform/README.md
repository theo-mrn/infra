# terraform

Les 5 VPS du cluster et k3s par-dessus.

| Nœud | Fournisseur | IP | Rôle |
|---|---|---|---|
| master | Hostinger (DC 15) | 76.13.44.160 | k3s server |
| worker | Hostinger (DC 15) | 217.65.146.24 | agent |
| worker2 | Hostinger (DC 25, Düsseldorf) | 179.198.197.71 | agent |
| sgp1 | OVH Singapour | 51.79.145.2 | agent, taint `infra.afflair.app/region=ap-sg:NoSchedule` |
| sgp2 | OVH Singapour | 139.99.46.214 | agent, même taint |

## Utilisation

Toujours `./tf.sh` (terraform + identifiants du Trousseau macOS) :

```bash
./tf.sh plan
./tf.sh apply
```

Identifiants attendus dans le Trousseau : `hostinger-api-token`, `ovh-application-key`,
`ovh-application-secret`, `ovh-consumer-key`, `netbird-pat`
(`security add-generic-password -a "$USER" -s <nom> -w`).

`terraform.tfvars` (non versionné) : `netbird_admin_user_id = "<ID NetBird de ton compte>"`.

`netbird-pat` est le token du service user NetBird `Terraform` : **expire au bout d'un an**,
à renouveler dans la console NetBird (Users → Service Users).

## Structure

```
main.tf               imports, appels des modules, kubeconfig
nodes.tf              inventaire des VPS
cluster.auto.tfvars   membres du cluster
providers.tf · variables.tf · outputs.tf · tf.sh
modules/
  hostinger-vps/      VPS Hostinger : réinstallation, script post-installation
  ovh-vps/            VPS OVH
  netbird/            groupes, setup key, politique admins → k3s-nodes (SSH et API)
  k3s-node/           un nœud : bootstrap (compte ubuntu) → netbird → system (SSH, ufw) → k3s
```

## Ajouter un nœud

Le déclarer dans `nodes.tf`, l'ajouter à `cluster_nodes`, puis `./tf.sh apply`.
Un nœud Hostinger est **réinstallé** (disque effacé) ; un nœud OVH rejoint tel quel.
Ne jamais retirer un nœud de `cluster_nodes`.

## Accès

Par NetBird uniquement (client NetBird connecté sur le poste, compte dans le groupe `admins`) :

- SSH : `ssh ubuntu@<nœud>.netbird.cloud` (root et mots de passe refusés)
- kubectl : `export KUBECONFIG=$PWD/kubeconfig.yml` (`https://master.netbird.cloud:6443`)

SSH et l'API k3s ne répondent plus sur les IP publiques. Seuls 80/443 et le port NetBird (51830/udp) y sont ouverts.

**Si NetBird est indisponible** : le compte `ubuntu` n'a pas de mot de passe, la console web des
hébergeurs ne suffit pas. Hostinger : réinitialiser le mot de passe root dans hPanel puis console
du navigateur. OVH : redémarrer en mode rescue depuis l'espace client.

## Pièges

- Détruire un `hostinger_vps` / `ovh_vps` **résilie le VPS** : `prevent_destroy` sur chacun.
- Hostinger : le script post-installation reste minimal, leur WAF bloque tout script qui touche à sudoers ou sshd.
- OVH : renseigner `image_id` ou `public_ssh_key` déclenche une réinstallation.
- State local (`terraform.tfstate`, gitignoré) : contient le token k3s, à ne pas perdre.
