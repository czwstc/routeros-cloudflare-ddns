# RouterOS Cloudflare DDNS

[English](../README.md) | [简体中文](README.zh-CN.md) | [繁體中文](README.zh-TW.md) | [日本語](README.ja.md) | [हिन्दी](README.hi.md) | [Español](README.es.md) | [العربية](README.ar.md) | **Français**

Script DDNS Cloudflare pour MikroTik RouterOS 7. **Un script et un tableau suffisent pour garder à jour plusieurs enregistrements DNS liés à plusieurs interfaces**, par exemple deux lignes PPPoE et un LAN IPv6.

- Aucun ID d'enregistrement à chercher : les enregistrements sont trouvés par nom, et créés s'ils n'existent pas
- Enregistrements A (IPv4) et AAAA (IPv6) ; un même nom peut avoir les deux
- N'appelle l'API Cloudflare que si une IP change, avec une revérification toutes les 6 heures par défaut
- Le jeton d'API est dans un fichier à part sur le routeur, jamais dans le script, `/export` ou Git
- Chaque création, mise à jour, omission et échec est écrit dans `CFDDNS/history.log`
- Nécessite **RouterOS 7.13 ou plus récent**

## Sommaire

- [Principe](#how)
- [Fichiers](#files)
- [Étape 1 : Configurer Cloudflare](#step1)
- [Étape 2 : Mettre le jeton sur le routeur](#step2)
- [Étape 3 : Modifier les paramètres du script](#step3)
- [Étape 4 : Installer le script](#step4)
- [Étape 5 : Tester en dry-run, puis activer](#step5)
- [Lire history.log](#history)
- [Dépannage](#troubleshooting)
- [FAQ](#faq)

<a id="how"></a>
## Principe

Votre fournisseur d'accès attribue au routeur une IP publique qui peut changer à tout moment. Le DDNS (DNS dynamique) fait en sorte qu'un nom de domaine, comme `home.example.com`, pointe toujours vers l'IP actuelle. Chaque minute, le script lit l'adresse de chaque interface de son tableau. Si une adresse change, il demande à Cloudflare de mettre à jour l'enregistrement DNS correspondant.

<a id="files"></a>
## Fichiers

| Fichier | Description |
|---|---|
| [`cf-ddns.fr.rsc`](cf-ddns.fr.rsc) | Le script, commenté en français. Les paramètres sont au début |
| [`../cf-ddns.rsc`](../cf-ddns.rsc) | Version commentée en anglais. Le code est identique dans toutes les langues ; seuls les commentaires changent |
| [`../CHANGELOG.md`](../CHANGELOG.md) | Historique des modifications |

Sur le routeur, le script utilise un dossier nommé `CFDDNS/` :

| Fichier sur le routeur | Contenu | Créé par |
|---|---|---|
| `CFDDNS/cf-ddns.rsc` | Le fichier du script envoyé (peut être supprimé après l'installation) | Vous |
| `CFDDNS/token.txt` | Votre jeton d'API Cloudflare | Vous |
| `CFDDNS/history.log` | Historique des exécutions, ~16 derniers Ko | Le script |

<a id="step1"></a>
## Étape 1 : Configurer Cloudflare

Si votre domaine est déjà sur Cloudflare, passez 1.1 et 1.2.

### 1.1 Créer un compte et ajouter votre domaine

1. Inscrivez-vous sur <https://dash.cloudflare.com/sign-up> et validez votre adresse e-mail.
2. Dans le tableau de bord, cliquez sur **Add a domain** (parfois **Add site**), saisissez votre domaine (par exemple `example.com`) et continuez.
3. Choisissez l'offre **Free** (gratuite).
4. Cloudflare analyse vos enregistrements DNS existants. Vérifiez la liste et continuez.

### 1.2 Faire pointer votre domaine vers les serveurs de noms de Cloudflare

1. Cloudflare affiche deux serveurs de noms, par exemple `ada.ns.cloudflare.com` et `bob.ns.cloudflare.com`.
2. Connectez-vous chez le bureau d'enregistrement où vous avez acheté le domaine (OVHcloud, Gandi, Namecheap, etc.). Trouvez le réglage des serveurs de noms (serveurs DNS) du domaine et remplacez ceux qui existent par les deux de Cloudflare.
3. Revenez sur Cloudflare et cliquez sur **Check nameservers**. Cela peut prendre de quelques minutes à 24 heures. Ensuite, le domaine apparaît comme **Active** et Cloudflare vous envoie un e-mail.

### 1.3 Trouver votre Zone ID

1. Dans le tableau de bord, cliquez sur votre domaine.
2. Sur la page **Overview** (Vue d'ensemble), descendez un peu. La colonne de droite contient une section **API** avec le **Zone ID**. Cliquez pour le copier.

Le Zone ID n'est pas secret. L'Account ID affiché à côté n'est pas nécessaire.

### 1.4 Créer un jeton d'API

1. Cliquez sur l'icône de profil (en haut à droite) → **My Profile** → **API Tokens**, ou ouvrez <https://dash.cloudflare.com/profile/api-tokens>.
2. Cliquez sur **Create Token**.
3. À côté de **Edit zone DNS**, cliquez sur **Use template**.
4. Dans **Zone Resources**, choisissez `Include` → `Specific zone` → votre domaine. Ne choisissez pas « All zones » : si le jeton fuit, seul ce domaine est concerné.
5. Cliquez sur **Continue to summary** → **Create Token**.
6. **Copiez le jeton tout de suite.** Cloudflare ne l'affiche qu'une fois. Si vous le perdez, créez-en un nouveau.

Traitez le jeton comme un mot de passe : quiconque le possède peut modifier le DNS de ce domaine.

### 1.5 Choisir vos noms DNS

Choisissez un nom par interface, par exemple :

| Nom | Type | Interface |
|---|---|---|
| `wan1.home.example.com` | A | `pppoe-out1` |
| `wan2.home.example.com` | A | `pppoe-out2` |
| `v6.home.example.com` | AAAA | `bridge` |

Inutile de créer ces enregistrements dans Cloudflare : le script les crée lors de sa première vraie exécution.

<a id="step2"></a>
## Étape 2 : Mettre le jeton sur le routeur

### Format de token.txt

Le fichier contient **uniquement le jeton, sur une ligne** : pas de guillemets, pas de `token=`, rien d'autre.

```
AbCdEf0123456789-example-token-not-real
```

Les espaces et sauts de ligne sont supprimés à la lecture, un saut de ligne final ne pose donc pas de problème.

### Méthode A : envoyer le fichier (recommandé)

Ainsi, le jeton ne reste pas dans l'historique du terminal.

1. Sur votre ordinateur, créez un fichier texte nommé `token.txt` et collez-y le jeton.
2. Envoyez-le sur le routeur, au choix :
   - **WinBox ou WebFig** : ouvrez **Files**, créez un dossier nommé `CFDDNS` (s'il n'existe pas), ouvrez-le et envoyez `token.txt` (le glisser-déposer fonctionne dans WinBox).
   - **scp** : `scp token.txt admin@<IP du routeur>:CFDDNS/token.txt`
3. Supprimez `token.txt` de votre ordinateur.

### Méthode B : le saisir dans le terminal du routeur

Dans WinBox, cliquez sur **New Terminal**, puis lancez :

```
/file add name=CFDDNS type=directory
/file add name=CFDDNS/token.txt contents="VOTRE_JETON"
/console clear-history
```

La dernière ligne efface l'historique du terminal pour que le jeton ne puisse pas être rappelé avec la flèche du haut.

> Ne commitez jamais `token.txt` dans Git. Le `.gitignore` de ce dépôt l'ignore déjà.

<a id="step3"></a>
## Étape 3 : Modifier les paramètres du script

Téléchargez [`cf-ddns.fr.rsc`](cf-ddns.fr.rsc) (sur GitHub, ouvrez le fichier et cliquez sur **Download raw file**), puis **renommez-le en `cf-ddns.rsc`**. Ouvrez-le dans un éditeur de texte et modifiez uniquement le bloc entre `===== Paramètres =====` et `===== Fin des paramètres =====` :

```
:local zone "YOUR_ZONE_ID"
:local dir "CFDDNS"
:local ttl 120
:local dry true
:local recheckRuns 360

:local records {
  {name="wan1.home.example.com"; type="A"; iface="pppoe-out1"};
  {name="wan2.home.example.com"; type="A"; iface="pppoe-out2"};
  {name="v6.home.example.com"; type="AAAA"; iface="bridge"}
}
```

| Paramètre | Signification |
|---|---|
| `zone` | Votre Zone ID de l'étape 1.3 |
| `dir` | Le dossier sur le routeur. En général, ne pas modifier |
| `ttl` | TTL en secondes des enregistrements créés ou mis à jour |
| `dry` | `true` : écrit seulement dans history.log ce qui serait fait, sans modifier Cloudflare. Gardez `true` pour la première exécution |
| `recheckRuns` | Revérifie auprès de Cloudflare toutes les N exécutions. Avec un planificateur à 1 minute, 360 = 6 heures |

Chaque ligne de `records` est un enregistrement DNS. Pour ajouter une interface, ajoutez une ligne. Chaque ligne se termine par `;` sauf la dernière.

| Champ | Obligatoire | Signification |
|---|---|---|
| `name` | Oui | Nom de domaine complet. Les jokers fonctionnent, par exemple `*.home.example.com` |
| `type` | Oui | `A` (IPv4) ou `AAAA` (IPv6) |
| `iface` | Oui | L'interface d'où lire l'adresse, par exemple `pppoe-out1` ou `bridge` |
| `private` | Non | `true` autorise les adresses privées/CGNAT (10/8, 172.16/12, 192.168/16, 100.64/10). Elles sont ignorées par défaut |

**Trouver les noms d'interface :** dans WinBox, ouvrez **IP → Addresses** (IPv4) ou **IPv6 → Addresses** (IPv6). La colonne **Interface** indique le nom à utiliser. Dans le terminal : `/ip address print` ou `/ipv6 address print`.

Remarques :

- Les enregistrements A utilisent la première IPv4 valide de l'interface. Les AAAA utilisent la première IPv6 globale et non obsolète (`fe80::` et `fc00::/7` sont ignorées).
- Pour les enregistrements existants, seuls l'IP et le TTL changent ; le réglage du proxy Cloudflare (nuage orange) n'est pas touché. Les nouveaux enregistrements sont créés en DNS uniquement.
- Un enregistrement par nom et par type.
- Plusieurs noms sur la même IP : laissez le script mettre à jour un seul enregistrement et, dans Cloudflare, ajoutez les autres noms en **CNAME** pointant vers lui. Quand l'IP change, le script ne fait qu'un appel d'API.

<a id="step4"></a>
## Étape 4 : Installer le script

1. Vérifiez votre version de RouterOS : WinBox **System → Resources**, ou `/system resource print`. Il faut la 7.13 ou plus récente.
2. Envoyez votre `cf-ddns.rsc` modifié dans le dossier `CFDDNS/` du routeur (comme le jeton à l'étape 2).
3. Dans le terminal, lancez :

```
/system script add name=cf-ddns policy=read,write,test,ftp source=[/file get CFDDNS/cf-ddns.rsc contents]
```

Pour mettre à jour le script plus tard, envoyez le nouveau fichier puis lancez :

```
/system script set cf-ddns source=[/file get CFDDNS/cf-ddns.rsc contents]
```

Sans envoyer de fichier : dans WinBox, ouvrez **System → Scripts**, cliquez sur **+**, nommez-le `cf-ddns`, cochez **read**, **write**, **test** et **ftp**, collez tout le fichier dans **Source** et cliquez sur **OK**.

<a id="step5"></a>
## Étape 5 : Tester en dry-run, puis activer

Lancez-le une fois avec `dry=true` :

```
/system script run cf-ddns
/file print detail where name="CFDDNS/history.log"
```

Si la commande affiche `syntax error` ou une autre erreur, le script ne s'est pas exécuté. Voir [Dépannage](#troubleshooting).

history.log doit contenir des lignes comme :

```
2026-12-06 18:40:01 DRY A wan1.home.example.com: would create, (none) -> 203.0.113.10 (pppoe-out1)
2026-12-06 18:40:02 DRY AAAA v6.home.example.com: would update 0123abcd..., 2001:db8::1 -> 2001:db8::2 (bridge)
2026-12-06 18:40:02 SKIP A wan2.home.example.com: no usable address on pppoe-out2
```

Quand les noms et les IP sont corrects :

1. Remplacez `:local dry true` par `:local dry false` et mettez à jour le script (étape 4).
2. Lancez `/system script run cf-ddns` une fois. history.log affiche `CREATE` ou `UPDATE`, et les enregistrements apparaissent dans **DNS → Records** sur Cloudflare.
3. Ajoutez un planificateur pour l'exécuter chaque minute :

```
/system scheduler add name=cf-ddns interval=1m on-event="/system script run cf-ddns" policy=read,write,test,ftp
```

<a id="history"></a>
## Lire history.log

Chaque ligne a la forme : `date heure ACTION TYPE nom: détails`

| Action | Signification |
|---|---|
| `CREATE` | L'enregistrement n'existait pas et a été créé |
| `UPDATE` | L'IP a changé et l'enregistrement a été mis à jour |
| `SKIP` | Aucune adresse utilisable sur l'interface (noté une fois chaque fois que cela commence) |
| `FAIL` | Erreur d'API ou autre ; nouvelle tentative à l'exécution suivante |
| `DRY` | Ce qui serait fait, en mode dry-run |

<a id="troubleshooting"></a>
## Dépannage

| Symptôme | À vérifier |
|---|---|
| Rien dans history.log après une exécution | Lancez `/system script run cf-ddns` dans le terminal et lisez l'erreur affichée. Vérifiez la version de RouterOS (7.13+) |
| `token file CFDDNS/token.txt not found` | Les noms de fichier et de dossier sont sensibles à la casse. Vérifiez avec `/file print` |
| `lookup failed` ou `status 400/403` | Jeton incorrect, expiré, ou sans droit de modifier cette zone. Vérifiez aussi le Zone ID |
| `SKIP ... no usable address` | Nom d'interface erroné, interface hors ligne, ou (enregistrements A) adresse privée/CGNAT |
| `previous run still active` | Une exécution précédente a été interrompue. Le verrou est levé automatiquement après 5 exécutions ignorées |
| Commentaires illisibles après un collage | Utilisez le `cf-ddns.rsc` en anglais ; le code est identique dans toutes les langues |

Plus de détails :

- Les échecs vont aussi dans le journal système : `/log print where message~"cf-ddns"`
- Dernière IP envoyée pour chaque enregistrement : `:global CfDdnsCache; :put $CfDdnsCache`
- Forcer une revérification complète à la prochaine exécution : `:global CfDdnsCache; :set CfDdnsCache`

<a id="faq"></a>
## FAQ

**L'offre gratuite de Cloudflare suffit-elle ?** Oui.

**Puis-je l'utiliser avec un certificat joker ?** Dans le DNS, le joker doit être une étiquette entière (`*.home.example.com`) ; `*-wan.home.example.com` n'est pas valide. Pour des noms comme `a-wan.home.example.com`, créez des CNAME pointant vers un enregistrement mis à jour par le script ; un certificat `*.home.example.com` les couvre.

**Cela fonctionne-t-il avec un préfixe IPv6 dynamique ?** Oui. Associez un enregistrement AAAA à l'interface qui porte l'adresse de votre préfixe (souvent `bridge`).

**Le jeton apparaît-il dans les exports ou sauvegardes ?** Il n'apparaît pas dans la sortie de `/export`. C'est un fichier ordinaire du routeur : toute personne pouvant copier les fichiers du routeur (WinBox **Files**, scp) peut le lire. Protégez bien l'accès au routeur.

## Licence

MIT
