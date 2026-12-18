---
name: paperpro
description: Envoyer des documents, captures d'écran, PDF ou notes vers la tablette reMarkable Paper Pro de l'utilisateur (app Paper Desk), en couleur. À utiliser quand l'utilisateur demande de lui « envoyer », « montrer sur la tablette », « mettre sur le reMarkable », de faire une capture d'une page web / d'un site en dev (localhost) pour la voir, ou quand il travaille depuis la tablette (variable DESKD_SESSION présente) et qu'un résultat visuel (rendu d'une page, graphique, PDF généré, rapport) serait utile à voir.
---

# Envoyer vers la tablette (Paper Desk)

L'utilisateur lit souvent ses terminaux depuis une reMarkable Paper Pro (écran couleur
e-paper) via l'app **Paper Desk**. Quand la variable d'environnement `DESKD_SESSION`
existe, ce terminal est affiché sur la tablette : l'utilisateur **ne voit pas l'écran
du PC** (souvent éteint). Pour lui montrer quelque chose de visuel, il faut l'envoyer.

La commande `paper` est dans le PATH (sinon :
`node "{{PAPER_JS}}"`).
Tout ce qui est envoyé arrive dans l'onglet **Reçus** de la tablette, daté et rattaché
au terminal d'origine ; une notification s'affiche.

## Commandes

```powershell
paper send rapport.pdf --title "Rapport mensuel" --note "version 2"
paper send capture.png schema.svg.png        # plusieurs fichiers
paper send notes.md                           # Markdown rendu proprement
paper send page.html                          # HTML -> converti en PDF (couleurs conservées)
paper shot --url localhost:3000 --title "Accueil après correctif"   # capture format tablette (1620x2160)
paper shot --url localhost:3000/dashboard --full                    # page entière (PDF multi-pages)
paper pdf --url https://exemple.com/doc       # page web en PDF
paper shot --window "Chrome"                  # fenêtre du PC (peut être noire si écrans éteints)
paper note "Le build est passé, 3 tests corrigés"                    # note courte
"# Résumé`n`n- point 1" | paper note --title "Résumé"                # Markdown sur stdin
paper notify "Migration terminée"             # simple notification
paper status                                  # service et tablette connectés ?
```

## Bonnes pratiques

- **Préférer `paper shot --url`** (Chrome sans écran) à `--window` / `--screen` : le PC de
  l'utilisateur n'a pas de sortie vidéo quand les écrans sont éteints, donc les
  captures de fenêtre peuvent être noires. `--url` fonctionne toujours, y compris pour
  `localhost` (serveurs `npm run dev` / `bun run dev`).
- Pour un graphique (matplotlib, etc.) : enregistrer en PNG (fond blanc, ≥ 1200 px de
  large) puis `paper send`.
- Pour un long texte à lire posément (plan, rapport, diff commenté) : écrire un `.md`
  puis `paper send`, plutôt qu'un long message dans le terminal.
- Toujours mettre un `--title` parlant : c'est ce qui s'affiche dans la liste.
- L'écran est en couleur (palette atténuée) : les couleurs sont utiles, mais éviter les
  textes clairs sur fond clair.
- Si `paper` répond que le service ne tourne pas, le signaler à l'utilisateur au lieu
  de réessayer en boucle.
