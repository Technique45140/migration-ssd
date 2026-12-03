# Migration SSD

Outils pour passer un poste Windows d'un ancien SSD à un nouveau, en réinstallant Windows
proprement puis en récupérant l'environnement de l'utilisateur (logiciels, Wi-Fi, fichiers,
Firefox, Axisanté, raccourcis).

## Utilisation

Deux façons de lancer les outils, au choix :
- `MigrationSSD-Assistant.exe` : fenêtre qui reconnaît l'ancien ou le nouveau poste et propose
  la bonne action (recommandé) ;
- `MigrationSSD.exe` : menu en mode console.

1. **Sur l'ancien poste** (démarré sur l'ancien SSD) : assistant, « Exporter cet ancien
   poste » (ou console, choix **1**), puis suivre l'écran « Avant d'éteindre ce PC »
   (clé BitLocker, mots de passe Chrome / Edge en CSV dans `C:\Migration`).
2. Installer Windows 11 sur le nouveau SSD (ancien SSD débranché).
3. Si Axisanté est utilisé : l'installer sur le nouveau poste, **même version** que l'ancien.
4. **Sur le nouveau poste**, ancien SSD branché en USB : assistant, « Tout restaurer »
   (ou console, choix **2**).
5. Lire le rapport de migration (créé sur le Bureau), traiter les lignes « À reprendre »,
   puis effacer le dossier `Migration` de l'ancien SSD (proposé quand tout est OK).
6. Garder l'ancien SSD quelques semaines en lieu sûr, puis l'effacer de façon sécurisée
   (il contient des données de santé).

**Premier lancement :** les exe ne sont pas signés (pas de certificat de signature de code).
Windows SmartScreen peut afficher « Windows a protégé votre ordinateur » : cliquer sur
« Informations complémentaires » puis « Exécuter quand même ». Avant cela, vérifier son
empreinte avec `Get-FileHash .\MigrationSSD.exe` et la comparer au fichier
`SHA256SUMS.txt` livré avec. Même chose pour `MigrationSSD-Assistant.exe`.

Les scripts se lancent aussi sans l'exe, dans PowerShell en administrateur :

```powershell
Set-ExecutionPolicy -Scope Process Bypass -Force
& ".\scripts\2-restaurer-nouveau.ps1" -Etapes Imprimantes,Raccourcis
```

## Contenu

| Chemin | Rôle |
|---|---|
| `scripts/1-export-ancien.ps1` | Export depuis l'ancien poste |
| `scripts/2-restaurer-nouveau.ps1` | Restauration sur le nouveau poste (options décrites en tête du fichier : `-Etapes`, `-Source`, `-Utilisateur`, `-Confirme`, `-IgnorerEspace`, `-ForcerVersionAxisante`, `-Rapport`…) |
| `lanceur/` | Source du lanceur console `MigrationSSD.exe` (C, MinGW) |
| `assistant/` | Source de l'assistant fenêtré `MigrationSSD-Assistant.exe` (C# WinForms, .NET Framework 4) et logo A2LTI |
| `build.sh` | Compile les deux exe et `dist/SHA256SUMS.txt` (paquets `gcc-mingw-w64-x86-64` et `mono-devel`) |
| `assets/` | Icône de l'application : `icone.svg` (source) et `icone.ico` (16 à 256 px) |
| `docs/` | Audit et spécifications des versions |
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
