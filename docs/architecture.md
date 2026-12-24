# Paper Desk — fonctionnement interne

## Vue d'ensemble

```
 Tablette (reMarkable Paper Pro, xochitl Qt 6)            PC Windows
 ┌──────────────────────────────────────┐               ┌───────────────────────────────────────────┐
 │ AppLoad charge tablet/app :          │               │ pc/src/main.js — service Node, port 8765  │
 │  stub/Stub.qml (dans resources.rcc)  │               │  HTTP + WebSocket, jeton obligatoire      │
 │   └─ charge ui/*.qml en HTTP depuis  │               │                                           │
 │      le relais (URL neuve à chaque   │   WebSocket   │  sessions.js  terminaux ouverts depuis la │
 │      chargement)                     │ ◄───────────► │               tablette : node-pty (ConPTY)│
 │ backend/entry — relais Go :          │  USB :        │               + @xterm/headless           │
 │  127.0.0.1:7780  WebSocket ↔ PC      │  10.11.99.2   │  pcterms.js   terminaux déjà ouverts sur  │
 │  127.0.0.1:7781  /ui, /blob (cache   │  Tailscale :  │               le PC → bin/consolehelper   │
 │                  des fichiers reçus) │  SOCKS 1055   │  files.js, projects.js, inbox.js,         │
 │  choisit la route (USB puis Tailscale)│              │  render.js (Edge headless, PyMuPDF)       │
 └──────────────────────────────────────┘               └───────────────────────────────────────────┘
```

## Pourquoi c'est économe

- Le PC garde l'état complet de chaque écran de terminal. Il n'envoie que les **lignes modifiées**, au plus une fois par `frameInterval` (250 ms par défaut, 1 s en mode « Économe »).
- Rien n'est envoyé pour un terminal que personne ne regarde. Le reste du temps, seuls les aperçus de la liste circulent, toutes les 5 s.
- Les fichiers ne transitent pas pour copier ou coller : ces opérations ont lieu sur le PC. Seuls les fichiers ouverts (Reçus, aperçus) sont téléchargés, puis gardés en cache sur la tablette.
- Le PC attend l'accusé de réception des écrans (`session.ack`) : deux au plus sont en route. Sur un réseau lent, la tablette saute directement au dernier état au lieu de rattraper un retard.
- Terminal : l'historique et l'écran en direct forment une seule liste (`TerminalView.qml`). Chaque ligne d'historique a un numéro fixe et sa place dès le départ, puis elle est remplie quand elle arrive. Le texte suit le doigt sans attendre le PC.
- Toutes les listes suivent le doigt (`Pager.qml`). Pendant le geste, `FastInk.qml` active le mode d'encre rapide de xochitl (`ScreenModeItem`, mode `Animation`, module `xofm.libs.epaper`) : environ 23 images par seconde au lieu de 10, mesuré sur une Paper Pro. Quitter ce mode fait redessiner toute la zone (environ une demi-seconde, bien visible) : pour du texte, il reste donc actif jusqu'à ce qu'on quitte la page ou qu'on touche ⋯ → Redessiner. Les images et les PDF reviennent au rendu net à l'arrêt.

## Liaison avec le PC (`tablet/backend/link.go`)

- `wifi.go` : quand l'interface est ouverte, il coupe l'économie d'énergie du Wi-Fi (latence) et relance le Wi-Fi si NetworkManager se croit connecté alors que la radio ne l'est plus. Ce cas a été vu après une mise en veille.
- Le relais garde lui-même la connexion ; l'interface ne parle qu'à lui, en local.
- Les routes (USB, Tailscale) sont essayées ensemble, la dernière bonne avec 500 ms d'avance. Un essai a 30 s pour aboutir, et rien ne l'interrompt.
- Après 9 s de silence, l'interface affiche « Réseau lent ». Après 12 s, une seconde connexion se prépare, et l'ancienne reste utilisée si elle revient.
- L'interface reçoit `{t:'link', state:'connecting'|'up'|'slow'}` et `{t:'download', …}` pour ses barres de chargement.
- Compatibilité : `hello` renvoie `features`. Sans `git` ou `ack`, l'interface garde l'ancien comportement.

## Format d'un écran

```
{ t: 'screen', id, cols, rows, full, cur: [x, y, visible], lines: [[row, runs]] }
run = [colonne, texte, fg, bg, flags]      '' = couleur par défaut ; flags : 1 gras, 16 atténué, …
```

## Terminaux déjà ouverts sur le PC (`consolehelper`)

`pc/consolehelper` est un petit programme Go. Il dialogue avec le service en JSON, une ligne par requête : `list`, `read`, `wthistory`, `input`, `key`, `clip`, `clipseq`.

- **Lecture et écriture des consoles** :
  - il s'attache à chaque console avec `AttachConsole` ;
  - il lit l'écran avec `ReadConsoleOutputW` ;
  - il tape avec `WriteConsoleInputW` ;
  - cela marche sans focus et écrans éteints.
- **Historique** (`pc/src/pchistory.js`) : une console classique donne le sien. Celui de Windows Terminal n'est pas dans la console ; `uia.go` le lit par l'accessibilité de Windows (UI Automation, `TermControl`), sans focus ni touche envoyée.
  - L'onglet est reconnu en comparant son texte à l'écran de la console. En cas de doute (deux écrans identiques), rien n'est renvoyé.
  - Limites : seul l'onglet affiché par chaque fenêtre est lisible (même réduite), sans couleurs ; un programme en plein écran n'a pas d'historique. L'app tire alors au-delà du bord pour envoyer « Page haut ».
  - Les lignes sont numérotées et repliées côté PC comme sur la tablette. `gen` change quand l'historique n'est plus le même.
- **Consoles retenues** : celles de Windows Terminal, de VS Code, et les consoles classiques visibles.
- **État de Claude Code** : il se lit dans le titre de l'onglet (`✳` = attend une réponse ; une animation = travaille).
- **Presse-papiers** : le service surveille le numéro de séquence du presse-papiers. Il ignore les contenus marqués par les gestionnaires de mots de passe (`ExcludeClipboardContentFromMonitorProcessing`, `CanIncludeInClipboardHistory`).

## Mise à jour depuis la tablette (`pc/src/update.js`)

`update.start` récupère la branche en cours (avance rapide seulement, refus si des fichiers sont modifiés), recompile l'assistant console et le relais si leurs sources ont changé, puis démarre la nouvelle version sur un autre port avec des données jetables. Si elle répond, le service s'arrête et `run-hidden.vbs` le relance ; sinon tout est remis en place. La tablette suit les messages `update` ; après une coupure, `hello` lui redonne `rev` et `update`. Elle se met ensuite à jour elle-même (`/update`).

## Pièges connus

### Interface QML (xochitl)

- xochitl garde les composants QML en cache **par URL**, pour toute sa durée de vie. Le relais sert donc l'interface sous `/ui/<horodatage>/` avec un `qmldir` généré : chaque rechargement change d'URL.
- Modifier un objet `property var` puis le réaffecter ne déclenche rien. Il faut affecter une copie (`Object.assign({}, …)`).
- Certains noms entrent en collision avec ceux d'`Item` et cassent une page sans message clair :
  - une propriété `data` ;
  - un signal `clipChanged`, car `Item` a déjà `clip`.
- Les pointer handlers (`DragHandler`, `TapHandler`) ne reçoivent pas le toucher dans xochitl. `Flickable` et `MouseArea` le reçoivent.
- Ne pas placer de `MouseArea` ancrée (`anchors.fill`…) dans une `Column`.
- Les erreurs s'affichent avec `journalctl -u xochitl | grep qml`.

### PC

- xterm doit recevoir `windowsPty`, sinon sa copie de l'écran se décale de la console à chaque redimensionnement (test : `pc/test/resize.test.mjs`).
- Le `conhost.exe` de Windows 10 plante (« saturation de mémoire tampon ») au redimensionnement d'un terminal qui a un long historique. Sous Windows 10, `sessions.js` utilise la console plus récente fournie avec node-pty (`useConptyDll`).

### Système de la tablette

- `/etc` est un overlay, et la clé d'hôte SSH y est montée en bind. **Ne jamais faire `umount -R /etc`** : cela coupe SSH jusqu'à une restauration.
- Pour écrire durablement dans la partition système, procéder ainsi :
  1. `mount -o remount,rw /` ;
  2. `mount --bind / /tmp/x`, puis copier les fichiers sous `/tmp/x/etc/…` ;
  3. démonter `/tmp/x`, puis `mount -o remount,ro /`.

  C'est ce que fait `tools/install-tablet.sh` pour le service du triple appui.
- Tailscale tourne en espace utilisateur : les programmes de la tablette joignent le tailnet par le proxy SOCKS5 `127.0.0.1:1055`.

## Arborescence

```
pc/
  install.ps1, install-service.ps1, run-hidden.vbs   installation et service
  bin/paper.js        commande « paper » (envoi vers la tablette, hooks Claude)
  bin/setup-claude.js skill + hooks dans ~/.claude
  consolehelper/      helper Go (consoles et presse-papiers Windows)
  src/                service Node
  python/render.py    rendu PDF et image (PyMuPDF)
  shell/deskd-init.ps1  initialisation des shells PowerShell (dossier courant, commandes)
  web/index.html      client navigateur (téléphone)
tablet/
  app/                app AppLoad (manifest, stub, ui/*.qml, backend/entry)
  backend/            relais Go
  tripletap/          triple appui sur power → démarrer xovi
claude/skills/paperpro/  skill Claude Code (installée par setup-claude.js)
tools/                install-tablet.sh, deploy.sh, outils de test (capture, toucher, frappe),
                      uicheck.py (écrans), termcheck.py (terminal), badnet.mjs (mauvais réseau)
```
