# Migration SSD

Outils pour passer un poste Windows d'un ancien SSD à un nouveau, en réinstallant Windows
proprement puis en récupérant l'environnement de l'utilisateur (logiciels, Wi-Fi, fichiers,
Firefox, Axisanté, raccourcis).

## Utilisation

1. **Sur l'ancien poste** (démarré sur l'ancien SSD) : lancer `MigrationSSD.exe`, choix **1**.
   Exporter ensuite à la main les mots de passe Chrome / Edge en CSV dans `C:\Migration`.
2. Installer Windows 11 sur le nouveau SSD (ancien SSD débranché).
3. Si Axisanté est utilisé : l'installer sur le nouveau poste, **même version** que l'ancien.
4. **Sur le nouveau poste**, ancien SSD branché en USB : lancer `MigrationSSD.exe`, choix **2**.
5. Lire le récapitulatif, traiter les lignes « À REPRENDRE », puis supprimer le dossier
   `Migration` de l'ancien SSD (le script le propose).
6. Garder l'ancien SSD quelques semaines en lieu sûr, puis l'effacer de façon sécurisée
   (il contient des données de santé).

**Premier lancement de l'exe :** il n'est pas signé (pas de certificat de signature de code).
Windows SmartScreen peut afficher « Windows a protégé votre ordinateur » : cliquer sur
« Informations complémentaires » puis « Exécuter quand même ». Avant cela, vérifier son
empreinte avec `Get-FileHash .\MigrationSSD.exe` et la comparer au fichier
`MigrationSSD.exe.sha256` livré avec.

Les scripts se lancent aussi sans l'exe, dans PowerShell en administrateur :

```powershell
Set-ExecutionPolicy -Scope Process Bypass -Force
& ".\scripts\2-restaurer-nouveau.ps1" -RaccourcisSeulement
```

## Contenu

| Chemin | Rôle |
|---|---|
| `scripts/1-export-ancien.ps1` | Export depuis l'ancien poste |
| `scripts/2-restaurer-nouveau.ps1` | Restauration sur le nouveau poste (options `-Source`, `-Utilisateur`, `-AxisanteSeulement`, `-RaccourcisSeulement`, `-Confirme`) |
| `lanceur/` | Source du lanceur `MigrationSSD.exe` (C, MinGW) |
| `build.sh` | Compile `dist/MigrationSSD.exe` et son empreinte SHA-256 |
| `VERSION` | Numéro de version en cours |
| `CHANGELOG.md` | Notes de version |

## Publier une nouvelle version

1. Noter les changements dans `CHANGELOG.md`, section « Non publié ».
2. Choisir le numéro : correctif (1.0.**1**), nouvelle fonction (1.**1**.0) ou changement
   d'usage (**2**.0.0).
3. Mettre ce numéro dans `VERSION` et dans la ligne `$Version = '…'` de chaque script.
4. Renommer « Non publié » en `[x.y.z] — date`, puis recréer une section « Non publié » vide.
5. `./build.sh` (refuse si une version ne correspond pas).
6. `git commit`, puis `git tag -a vx.y.z -m "Version x.y.z"`.
