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
- Défilement : `Pager.qml` remet le contenu en place pendant le geste, puis saute d'une page au relâchement. L'écran à encre ne se redessine qu'une fois.

## Format d'un écran

```
{ t: 'screen', id, cols, rows, full, cur: [x, y, visible], lines: [[row, runs]] }
run = [colonne, texte, fg, bg, flags]      '' = couleur par défaut ; flags : 1 gras, 16 atténué, …
```

## Terminaux déjà ouverts sur le PC (`consolehelper`)

`pc/consolehelper` est un petit programme Go. Il dialogue avec le service en JSON, une ligne par requête : `list`, `read`, `input`, `key`, `clip`, `clipseq`.

- **Lecture et écriture des consoles** :
  - il s'attache à chaque console avec `AttachConsole` ;
  - il lit l'écran avec `ReadConsoleOutputW` ;
  - il tape avec `WriteConsoleInputW` ;
  - cela marche sans focus et écrans éteints.
- **Consoles retenues** : celles de Windows Terminal, de VS Code, et les consoles classiques visibles.
- **État de Claude Code** : il se lit dans le titre de l'onglet (`✳` = attend une réponse ; une animation = travaille).
- **Presse-papiers** : le service surveille le numéro de séquence du presse-papiers. Il ignore les contenus marqués par les gestionnaires de mots de passe (`ExcludeClipboardContentFromMonitorProcessing`, `CanIncludeInClipboardHistory`).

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
tools/                install-tablet.sh, deploy.sh, outils de test (capture, toucher, frappe)
```
