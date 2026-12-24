# Paper Desk

Les terminaux, les fichiers et le presse-papiers d'un PC Windows sur la **reMarkable Paper Pro**, en texte.
- Ce n'est pas un partage d'écran : la tablette reçoit des lignes de texte. Ça consomme peu de batterie et ça marche sur une connexion médiocre.
- On tape au clavier Type Folio dans Claude Code, Codex, OpenCode ou n'importe quel terminal du PC.
- Claude Code peut envoyer des PDF, des captures et des notes, en couleur, dans l'onglet **Reçus** de la tablette.

```
 reMarkable Paper Pro                                PC Windows
 ┌───────────────────────────┐   USB ou Tailscale   ┌──────────────────────────────────┐
 │ App AppLoad (QML)         │ ◄── lignes de texte ─┤ Service Node (port 8765)         │
 │ + relais Go (cache, hors  │ ─── frappes ───────► │  terminaux : ConPTY + xterm      │
 │   ligne, choix de route)  │                      │  terminaux déjà ouverts : helper │
 └───────────────────────────┘                      │  fichiers, presse-papiers, Reçus │
                                                    └──────────────────────────────────┘
```

---

## Installation (environ 30 minutes)

Il y a deux parties : le PC, puis la tablette. Chaque script peut être relancé sans risque, par exemple après un `git pull`.

### Ce qu'il faut

| Sur le PC | Installation |
|---|---|
| Windows 10 ou 11 | |
| Node.js 20 ou plus | `winget install OpenJS.NodeJS.LTS` |
| Go (compile le relais de la tablette et l'assistant console) | `winget install GoLang.Go` |
| Git pour Windows (fournit Git Bash, `ssh` et `scp`) | `winget install Git.Git` |
| Python 3, facultatif (aperçus PDF) | `winget install Python.Python.3.12` |
| Tailscale, pour l'accès à distance | `winget install Tailscale.Tailscale`, puis se connecter |

| Sur la tablette | |
|---|---|
| reMarkable Paper Pro, OS 3.29 (seule version testée) | |
| Le câble USB-C, pour l'installation | |

### Étape 1 — Le PC

```powershell
git clone <url-du-dépôt> paper-desk
cd paper-desk
powershell -ExecutionPolicy Bypass -File pc\install.ps1
```

Le script fait six choses :
1. il vérifie les prérequis ;
2. il installe les dépendances ;
3. il compile l'assistant console ;
4. il ajoute la commande `paper` au PATH ;
5. il relie Claude Code (skill `paperpro` et notifications) ;
6. il lance le service en arrière-plan. Ce service redémarre tout seul à chaque ouverture de session.

Options :
- `-NoClaude` : ne pas toucher à la configuration de Claude Code ;
- `-NoService` : ne pas lancer le service.

### Étape 2 — Mode développeur et accès SSH (tablette)

1. **Mode développeur** : sur la tablette, Paramètres → Général → Paper Tablet → Logiciel → Avancé → Mode développeur.
   ⚠️ La tablette est réinitialisée : synchronisez vos documents avant.
   Guide officiel : <https://developer.remarkable.com/documentation/developer-mode>.
2. Branchez la tablette en USB, puis notez le **mot de passe root**, généré par la tablette.
   - Il est dans la page « Copyrights and licenses », section « General Information », à côté de l'utilisateur `root`.
   - On y accède par Paramètres → Aide (ou À propos) ; le chemin varie selon la version.
   - Il change à chaque réactivation du mode développeur.
3. Dans Git Bash, créez une clé SSH et un alias `rmpp` :

   ```sh
   [ -f ~/.ssh/id_ed25519 ] || ssh-keygen -t ed25519 -N "" -f ~/.ssh/id_ed25519
   cat ~/.ssh/id_ed25519.pub | ssh root@10.11.99.1 'mkdir -p ~/.ssh && cat >> ~/.ssh/authorized_keys'
   printf '\nHost rmpp\n  HostName 10.11.99.1\n  User root\n' >> ~/.ssh/config
   ssh rmpp 'echo ok'      # doit répondre "ok" sans demander de mot de passe
   ```

### Étape 3 — Tailscale sur la tablette (pour l'accès à distance)

Installez **rmpp-tailscale** avec « rmpp setup » : <https://github.com/lorancecall/rmpp-packages#install>.
Cochez « Tailscale VPN and remote SSH », puis ouvrez Paramètres → Tailscale sur la tablette et scannez le QR code.

Sans Tailscale, Paper Desk ne marche qu'avec le câble USB branché.

### Étape 4 — La tablette

La tablette doit être branchée en USB. Dans Git Bash, à la racine du dépôt :

```sh
tools/install-tablet.sh
```

Le script fait cinq choses :
1. il installe xovi et AppLoad si nécessaire ;
2. il compile et copie l'app ;
3. il écrit la configuration de la tablette (le jeton du PC, et les routes USB et Tailscale) ;
4. il installe le « triple appui » sur le bouton power ;
5. il vérifie que SSH répond toujours.

Il ne fait jamais de `umount -R /etc`, qui casse SSH sur la Paper Pro (voir Dépannage).

### Étape 5 — Premier lancement

1. Appuyez **3 fois** sur le bouton power, à moins de 2 secondes d'intervalle. Cela démarre xovi, et l'écran se recharge.
2. Sur la tablette, ouvrez le menu → **AppLoad** → **Paper Desk**.
3. En haut à gauche, le point « en ligne » doit être plein.

**Test à faire avant de partir** : débranchez le câble, coupez le Wi-Fi du PC et passez la tablette en partage de connexion 4G. Paper Desk doit rester « en ligne » via Tailscale.

---

## Utilisation

| Onglet | Ce qu'on y fait |
|---|---|
| **Terminaux** | Liste les terminaux ouverts depuis la tablette, puis **ceux déjà ouverts sur le PC** (onglets Windows Terminal, consoles, terminaux VS Code). On peut taper dans tous. Les sessions où Claude attend une réponse sont mises en avant. **Fermer** arrête vraiment un terminal. « Reprendre… » liste les conversations Claude et Codex. |
| **Projets** | Les dossiers git et ceux où Claude a déjà tourné. **+ Ajouter un projet** ouvre un navigateur de dossiers. Chaque projet a ses boutons : Claude, Terminal, Fichiers, Git. |
| **Git** | Comme GitHub Desktop : fichiers modifiés, différences, commit, fetch, pull, push, historique, branches, mise de côté. Aussi par le bouton **Git** d'un terminal. |
| **Fichiers** | L'explorateur du PC : copier, couper, coller, renommer, corbeille, aperçus PDF et images, édition de texte, « Terminal ici », « ★ Projet ». |
| **Reçus** | Ce que Claude ou vous avez envoyé (PDF, captures, notes), en couleur, classé par jour et rattaché au terminal d'origine. Ce qui a été ouvert reste lisible hors ligne. |
| **Presse-papiers** | Tout ce qui est copié sur le PC (Ctrl+C) ou depuis la tablette. Touchez une entrée pour la coller dans un terminal. Les mots de passe copiés depuis un gestionnaire sont ignorés. |
| **PC** | Charge du PC, disques, annulation d'un `shutdown` programmé. Réglages : taille du texte, couleurs, cadence de rafraîchissement. |

**Dans un terminal**
- Le Type Folio tape directement dans le terminal.
- **Ctrl+Maj+C** copie et **Ctrl+Maj+V** colle.
- La barre du bas donne Échap, Tab, les flèches, Ctrl+C/D/R/L/Z et Maj+Entrée.
- Défilement : un glissement saute d'une page entière, en un seul rafraîchissement de l'écran à encre.
- Connexion lente : choisissez PC → Rafraîchissement → **Économe**.

**Après un redémarrage de la tablette** : appuyez 3 fois sur power, puis ouvrez AppLoad → Paper Desk. Tailscale redémarre tout seul.

### Dans un terminal

- **Défiler** : glissez un doigt, le texte suit. **Zoomer** : pincez à deux doigts, ou `A−` / `A+`.
- **Touches** : la pastille ⌨ s'ouvre en clavier flottant, à déplacer où vous voulez. Maintenez une flèche ou ⌫ pour la répéter. Un appui sur Ctrl, Alt ou Maj vaut pour la touche suivante, un appui long le verrouille.

### Envoyer vers la tablette : la commande `paper`

```powershell
paper send rapport.pdf --title "Rapport" --note "v2"   # PDF, image, .md, .txt, .html (converti en PDF)
paper shot --url localhost:3000 --title "Accueil"      # capture d'une page web, même écrans éteints
paper pdf --url https://exemple.com                    # page entière en PDF
paper note "Le build est passé"
paper notify "Migration terminée"
paper status                                           # service et tablette connectés ?
```

Claude Code connaît ces commandes grâce à la skill `paperpro`. Quand une session a été ouverte depuis la tablette, il reçoit aussi les notifications : « Claude attend une réponse », « Claude a fini ».

### Depuis un téléphone ou un autre ordinateur

Depuis un appareil du même tailnet, ouvrez `http://<IP Tailscale du PC>:8765/?token=<jeton>`.
- L'IP Tailscale s'obtient avec `tailscale ip -4`.
- Le jeton s'obtient avec `paper token`.

On y retrouve les terminaux (xterm.js) et les Reçus.

---

## Partir en laissant le PC allumé

Paper Desk n'affiche rien sur l'écran du PC. La plupart de ses fonctions ne dépendent donc d'aucun écran. Testé avec les moniteurs en veille, puis avec un écran virtuel seul (sorties physiques désactivées) :

| Fonction | Moniteurs en veille (testé) | Écran virtuel seul (testé) | Aucun écran du tout (attendu, non testé) |
|---|---|---|---|
| Terminaux ouverts depuis la tablette | oui | oui | oui (aucun rendu) |
| Lire et taper dans les terminaux du PC | oui | oui | oui (console, pas d'image) |
| Presse-papiers, fichiers | oui | oui | oui |
| Capture d'une page web, `paper shot <url>`, PDF | oui | oui | oui (Chrome sans fenêtre) |
| Capture d'une fenêtre ou du bureau (« Capturer… ») | oui | oui | peut échouer |

Seule la capture d'une fenêtre ou du bureau a besoin que Windows ait un écran, comme Parsec et AnyDesk. Si un moniteur coupé au bouton disparaît de Windows et qu'aucun autre écran n'existe, cette capture renvoie « Aucun écran actif sur le PC ». Pour l'éviter, garder un **écran virtuel** pendant l'absence, par exemple avec le pilote *Parsec Virtual Display Adapter*. Ce pilote ne garde son écran qu'aussi longtemps qu'un programme lui envoie un signal régulier.

Avant de partir :

1. **Alimentation** : jamais de veille ni d'hibernation sur secteur (`powercfg /change standby-timeout-ac 0` et `powercfg /change hibernate-timeout-ac 0`). Éteindre l'écran n'empêche rien.
2. **Session ouverte** : Paper Desk démarre à l'ouverture de session. Après un redémarrage (mise à jour Windows, coupure de courant), il ne repart qu'une fois quelqu'un connecté. Suspendre les mises à jour pendant l'absence. Si une coupure de courant est possible, régler le BIOS sur « allumer au retour du courant ». L'ouverture de session automatique contourne ce problème, mais elle laisse le PC ouvert à quiconque y a accès physiquement.
3. **Verrouillage** : ne pas verrouiller la session (Win+L). Les terminaux, les fichiers et les pages web devraient continuer de fonctionner (non testé), mais la capture du bureau échouerait.
4. **Essai** : depuis la tablette en 4G (Wi-Fi coupé), ouvrir un terminal, demander une capture de fenêtre et `paper shot https://example.com`.

## Sécurité

- Le service n'accepte que les adresses locales, USB (`10.11.99.0/24`) et Tailscale. Chaque requête doit en plus porter le jeton.
- Le jeton est dans `%LOCALAPPDATA%\PaperDesk\config.json` sur le PC, et dans `/home/root/.config/paperdesk/config.json` (chmod 600) sur la tablette.
- La tablette ne passe jamais par le Wi-Fi local, seulement par USB ou Tailscale. Le jeton ne circule donc pas en clair sur un réseau inconnu.
- ⚠️ Quiconque a la tablette déverrouillée a accès aux terminaux du PC. Mettez un code de verrouillage sur la tablette.

## Réglages (PC)

Le fichier `%LOCALAPPDATA%\PaperDesk\config.json` est créé au premier lancement. Les clés utiles :

| Clé | Rôle |
|---|---|
| `projectRoots` | dossiers dont chaque sous-dossier est un projet |
| `presets` | boutons de lancement (Claude Code, Codex, OpenCode…) : `{ id, label, cmd, group }` |
| `frameInterval` | délai minimum entre deux envois d'écran, en ms |

Redémarrez le service après une modification : `Stop-ScheduledTask PaperDesk; Start-ScheduledTask PaperDesk`.
⚠️ Cela ferme les terminaux ouverts depuis la tablette.

## Dépannage

| Symptôme | Que faire |
|---|---|
| « hors ligne » sur la tablette | `paper status` sur le PC. Vérifiez que Tailscale est connecté des deux côtés. Journaux : `%LOCALAPPDATA%\PaperDesk\logs\daemon.out`. |
| Paper Desk absent d'AppLoad | xovi n'est pas démarré : appuyez 3 fois sur power, ou lancez `ssh rmpp /home/root/xovi/start`. |
| Installer une nouvelle version | Sur la tablette : **PC → Tout mettre à jour** (le PC, puis la tablette). Sur le PC : `node pc\src\update.js`. La nouvelle version est essayée à part avant de remplacer l'ancienne. Les terminaux ouverts depuis la tablette sont fermés. |
| Un onglet Windows Terminal ne remonte pas loin | Seul l'onglet affiché dans sa fenêtre donne son historique : affichez-le sur le PC, ou mettez-le dans sa propre fenêtre. Claude Code en plein écran n'a pas d'historique. |
| Un terminal du PC n'apparaît pas | Seuls Windows Terminal, les consoles et VS Code sont lus. Relancez `pc\install.ps1` si Go n'était pas installé la première fois. |
| La page Git se trompe de Git | Le service préfère Git for Windows. Pour en imposer un autre, définissez la variable `PAPERDESK_GIT` (chemin de `git.exe`), puis redémarrez le service. |
| Erreur d'affichage d'une page | `ssh rmpp "journalctl -u xochitl --since -5min \| grep qml"` |
| SSH coupé (« kex_exchange_identification ») | **Ne redémarrez pas** la tablette. Ce problème vient d'outils qui démontent `/etc` (installeurs Vellum, `enable.sh` de xovi-tripletap) : ne les utilisez pas. |
| Après une mise à jour du système de la tablette | Relancez « Restore » dans rmpp setup, puis `tools/install-tablet.sh`. |

Désinstaller :
- **Côté PC** : `Unregister-ScheduledTask PaperDesk`, `node pc\bin\setup-claude.js --remove`, puis retirez `pc\bin` du PATH.
- **Côté tablette** : `ssh rmpp 'rm -rf /home/root/xovi/exthome/appload/paperdesk /home/root/.config/paperdesk'`.

---

## Développement

Le fonctionnement interne est décrit dans [docs/architecture.md](docs/architecture.md).

```sh
tools/deploy.sh                       # relais Go + interface → tablette
tools/deploy.sh ui                    # interface QML seulement (quelques secondes)
tools/lshot.sh out.png                # capture de l'écran de la tablette (paysage)
python tools/ltap.py X Y              # toucher simulé (paysage 2160×1620) ; X1 Y1 X2 Y2 = glissement
python tools/ktype.py "texte" --enter # frappe simulée sur le Type Folio (AZERTY)
node pc/test/send.cjs <requête> '<json>'   # requête directe au service (ex. sessions.list)
```

Après `tools/deploy.sh ui`, l'onglet PC → « Recharger l'interface » applique les changements sans redémarrer la tablette.

### Vérifier l'interface avant de déployer

```sh
pip install PySide6 PySide6-Addons    # une fois
python tools/uicheck.py               # ~5 min, service PC lancé
python tools/uicheck.py --only fichiers-perso,recus-pdf --no-scroll
```

Pour le terminal (taille, défilement, zoom, coupures), à travers un réseau mobile simulé :

```bash
python tools/termcheck.py --orient portrait
```

Le banc ouvre la vraie interface sur le PC, servie par le vrai relais de la tablette et branchée sur le service. Chaque écran est ouvert (page, feuille, sélection, visionneuse…) **en paysage et en portrait**. Pour chacun, le banc signale :

- un texte ou un bouton coupé, hors de l'écran ou qui dépasse de son cadre ;
- deux éléments qui se chevauchent ;
- une liste trop longue qui ne défile pas au doigt ;
- tout avertissement de Qt ;
- tout nom de propriété qui écrase un membre de Qt (`data`, `clip`…) ou que le Qt de la tablette refuse (`long`…).

Les captures sont rangées dans `%LOCALAPPDATA%\PaperDesk\uicheck\out`. Code de sortie 1 s'il reste un problème.

Un nouvel écran ou une nouvelle feuille s'ajoute à la liste `STATES` de `tools/uicheck.py`. Un état qui n'y figure pas n'est pas vérifié.

Sur la tablette, l'interface compile aussi tous ses composants au démarrage. Le résultat apparaît dans le journal du service : `selfcheck ok N composants`, ou l'erreur exacte.
