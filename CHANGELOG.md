# Notes de version — Migration SSD

Ce fichier suit le format [Keep a Changelog](https://keepachangelog.com/fr/1.1.0/).
Les numéros de version suivent la [gestion sémantique de version](https://semver.org/lang/fr/) :
`MAJEUR.MINEUR.CORRECTIF`.

- **MAJEUR** : changement qui oblige à modifier sa façon de s'en servir.
- **MINEUR** : nouvelle fonction, sans rien casser.
- **CORRECTIF** : correction de bug uniquement.

Chaque version publiée est marquée d'une étiquette Git (`v1.0.0`…). Les versions 0.x ont
été reconstituées a posteriori à partir de l'historique de travail.

## [Non publié]

## [1.2.1] — 2026-12-03

### Ajouté
- Icône de l'application (deux flèches autour d'un disque, sur fond bleu) pour les deux exe :
  barre des tâches, Explorateur, fenêtre de l'assistant. Source : `assets/icone.svg`,
  fichier Windows `assets/icone.ico` (16 à 256 px).

## [1.2.0] — 2026-12-03

### Modifié
- Nouvelle interface de l'assistant fenêtré, pour qu'on sache tout de suite s'il faut
  **exporter** ou **restaurer** :
  - un bandeau de couleur annonce « Ce PC est l'**Ancien poste** » (rouge) ou « Ce PC est le
    **Nouveau poste** » (bleu), avec le chemin des données et les raisons de la détection
    (date d'installation de Windows, export trouvé, Axisanté, profil) ;
  - un seul gros bouton fait l'action conseillée (« Exporter cet ancien poste »,
    « Tout restaurer sur ce PC » ou « Rechercher l'ancien SSD » si l'ancien SSD n'est pas branché) ;
  - un encadré « Ce n'est pas le bon PC ? » permet de basculer si la détection se trompe ;
  - le choix du disque et des étapes passe dans « Personnaliser », le journal dans
    « Afficher le détail » ;
  - logo A2LTI à droite du bandeau.
- Le bandeau affiche le résultat de la restauration (terminée, points à reprendre ou arrêt).

### Ajouté
- Écran « Export terminé / Avant d'éteindre ce PC » après l'export : clé BitLocker en grand
  (avec case « J'ai noté la clé »), boutons pour ouvrir Edge et Chrome à la page d'export des
  mots de passe, rappel de la suite, points à reprendre éventuels.
- `1-export-ancien.ps1 -Resultat 'fichier.txt'` : écrit le récapitulatif (clés BitLocker,
  points à reprendre) pour l'assistant.

## [1.1.1] — 2026-12-03

### Corrigé
- L'assistant fenêtré (`MigrationSSD-Assistant.exe`) plantait dès l'ouverture sous Windows
  (« Méthode introuvable : System.String.TrimStart(Char) »). Il est désormais compilé contre
  les assemblys de référence .NET Framework 4.8, ce qui empêche ce type d'erreur.
- Le lanceur console et les scripts ne changent pas (seul leur numéro de version suit).

## [1.1.0] — 2026-12-02

### Ajouté
- **Assistant fenêtré** `MigrationSSD-Assistant.exe` : poste détecté en tête, choix de
  l'ancien SSD dans une liste, bouton « Tout restaurer », une case par étape, barre de
  progression, journal en direct, résultat final, boutons « Ouvrir le rapport », « Ouvrir le
  journal des copies » et « Effacer le dossier Migration » (proposé seulement si tout est OK).
  Confirmation dans une fenêtre avant Axisanté ; si l'espace disque manque, la fenêtre propose
  de continuer quand même. La fenêtre ne se ferme pas pendant une opération. L'effacement du
  dossier Migration n'est proposé qu'après une restauration réussie comprenant les logiciels,
  le Wi-Fi et les imprimantes. Le lanceur console reste disponible.
- **Rapport de migration** HTML sur le Bureau de l'utilisateur (`Rapport migration
  AAAA-MM-JJ HHmm.html`) : poste, utilisateur, compte administrateur utilisé, espace disque,
  résultat par étape, vérification des copies, versions d'Axisanté, logiciels de l'ancien poste
  absents du nouveau, liste de ce qui reste à faire. Imprimable (ou « Imprimer en PDF »
  depuis le navigateur). Écrit aussi en cas d'arrêt sur erreur.
- **Imprimantes et lecteurs réseau** (nouvelle étape) : les ports IP sont recréés et
  l'imprimante est ajoutée si son pilote est présent ; sinon le port est prêt et le pilote à
  installer est indiqué. Imprimantes USB, WSD ou partagées signalées à installer à la main.
  Les lecteurs réseau sont inscrits dans le profil de l'utilisateur et se reconnectent à sa
  prochaine ouverture de session.
- **Vérification des copies** : après chaque copie, chaque fichier de l'ancien disque est
  recherché sur le nouveau avec sa taille. Stricte pour Axisanté, Firefox et la sauvegarde
  Axisanté (un fichier manquant ou différent est signalé) ; pour les dossiers utilisateur, un
  fichier déjà présent et différent est compté comme « conservé » ; indicative pour l'ancien
  AppData (fichiers verrouillés).
- **Contrôle de l'espace disque** avant toute copie : taille des copies, sauvegarde Axisanté,
  environ 15 Go pour les logiciels et 5 Go de marge, comparés à l'espace libre de C:. Arrêt
  avant de copier si c'est insuffisant (`-IgnorerEspace` pour passer outre).
- **Version d'Axisanté** comparée automatiquement (versions des programmes des dossiers
  AxiSoftware des deux disques) : copie refusée si elles diffèrent, si Axisanté n'est pas
  installé sur le nouveau poste ou si la comparaison est impossible
  (`-ForcerVersionAxisante` pour passer outre, en ligne de commande seulement). Également
  refusée si l'ancien SSD n'a que les données (`ProgramData`) sans le programme.
- Script 2 : choix des étapes avec `-Etapes` (`Logiciels, Wifi, Fichiers, Firefox, AppData,
  Imprimantes, Axisante, Raccourcis`), `-Rapport` pour choisir l'emplacement du rapport,
  `-Resultat` pour un récapitulatif lisible par programme.

### Modifié
- Les étapes s'affichent « Étape n/N : … » selon les étapes choisies.
- `-AxisanteSeulement` et `-RaccourcisSeulement` restent acceptés (équivalent de `-Etapes`).
- `build.sh` produit les deux exécutables et `dist/SHA256SUMS.txt`.

## [1.0.0] — 2026-12-02

Première version considérée comme utilisable chez un client. Corrige les points de l'audit
du 02/12/2026.

### Corrigé
- **Mauvais profil utilisateur** quand l'élévation administrateur est validée avec un autre
  compte (identifiants du technicien) : les scripts ciblent désormais l'utilisateur
  réellement connecté (propriétaire de l'Explorateur), pour l'export, la copie des fichiers,
  Firefox, l'ancien AppData, les lecteurs réseau et les raccourcis. Paramètre `-Utilisateur`
  pour forcer un nom.
- Le nom enregistré dans `utilisateur.txt` est celui du **dossier** de profil, qui peut
  différer du nom de compte (comptes Microsoft).
- **Axisanté** : si la sauvegarde du nouveau poste échoue, l'étape s'arrête sans rien remplacer.
- **Axisanté** : seuls les services dont l'exécutable est dans `AxiSoftware` ou dont le nom
  contient « Axisant » sont arrêtés (le service Windows AxInstSV n'est plus concerné).
- **Axisanté** : copie en `/COPY:DAT` ; les fichiers prennent les droits du dossier installé
  sur le nouveau poste au lieu de ceux des comptes de l'ancien Windows.
- Lanceur : une saisie trop longue ne déborde plus sur la question suivante ; le menu
  s'arrête au lieu de boucler si la console n'est plus lisible ; l'écran est effacé sans
  passer par `cmd.exe`.
- Option `-Source` : une lettre seule (`F`) est acceptée.
- Les dossiers de l'utilisateur (Bureau, Documents, OneDrive…) sont résolus avec **ses**
  variables d'environnement, jamais celles du compte administrateur.
- L'ancien SSD est reconnu à son fichier `Migration\utilisateur.txt` (toujours écrit),
  plus à `apps.json` : un export winget raté ne bloque plus la restauration.
- Lanceur : si le dossier `Migration` a été supprimé, l'ancien SSD est encore reconnu à ses
  dossiers `\Windows` et `\Users` (options 3 et 4), comme dans le script 2.

### Sécurité
- La sauvegarde `C:\Sauvegarde-Axisante-…` est réservée aux Administrateurs et à SYSTEM
  (données de santé) ; si ces droits ne peuvent pas être posés, rien n'est sauvegardé ni remplacé.
- En fin de restauration complète **sans point à reprendre**, proposition d'effacer le dossier
  `Migration` de l'ancien SSD (mots de passe Wi-Fi en clair) en tapant `SUPPRIMER`.

### Ajouté
- Lanceur : détection du poste (ancien / nouveau), lettre de l'ancien SSD, profil exporté et
  présence d'Axisanté affichés en tête ; un Windows installé depuis moins de 7 jours est
  considéré comme le nouveau poste ; action conseillée signalée ; confirmation si l'on lance
  l'export sur ce qui semble être le nouveau poste.
- Lanceur : résultat affiché à la fin de chaque action (terminé / points à reprendre / erreur).
- Scripts : récapitulatif final OK / À REPRENDRE et codes retour (0 OK, 2 à reprendre, 1 erreur).
- Axisanté : confirmation `OUI` obligatoire avant de remplacer les fichiers. Le paramètre
  `-Confirme` (mode sans questions) s'en passe et ne propose pas non plus d'effacer `Migration`.
- Export : contrôle du code retour de winget ; état BitLocker de **tous** les volumes fixes
  (clés USB exclues), alerte si un volume chiffré n'a pas de clé de récupération, message clair
  sur les éditions sans BitLocker.
- Journal `migration-copie.log` : liste des fichiers copiés et en échec (plus seulement les totaux).
- Raccourcis : signalement des épingles de barre des tâches corrigées (à réépingler si besoin).
- Numéro de version affiché dans le lanceur, les scripts et les propriétés de l'exe ;
  `build.sh` vérifie que tout porte la même version et que les scripts ont le BOM UTF-8.
- Fichier `version.txt` écrit dans `C:\Migration` à l'export ; la restauration signale
  si l'export a été fait avec une autre version.
- README : procédure de publication d'une version, avertissement SmartScreen (exe non signé)
  et empreinte SHA-256 livrée avec l'exe.

### Modifié
- Dépôt Git, `README.md`, spécification `docs/audit-2026-12-02.md` et ce fichier de notes
  de version.

## [0.5.0] — 2026-12-02

### Ajouté
- `MigrationSSD.exe` : lanceur unique avec menu (export, restauration complète, Axisanté
  seulement, raccourcis seulement), demande des droits administrateur, scripts embarqués.

## [0.4.0] — 2026-12-02

### Ajouté
- Récupération d'**Axisanté** : `Program Files\AxiSoftware`, `Program Files (x86)\AxiSoftware`
  et `ProgramData\Axi*`, avec sauvegarde préalable du nouveau poste, arrêt des services
  pendant la copie et refus si Axisanté est ouvert. Option `-AxisanteSeulement`.

### Modifié
- La correction des raccourcis est intégrée au script 2 (dernière étape), avec l'option
  `-RaccourcisSeulement`. Elle a d'abord été livrée seule le 01/12 avant l'ajout d'Axisanté.

### Supprimé
- `3-corriger-raccourcis.ps1`, remplacé par l'étape du script 2.

## [0.3.0] — 2026-12-01

### Ajouté
- `3-corriger-raccourcis.ps1` : redirige vers `C:\` les raccourcis du Bureau, du menu
  Démarrer et de la barre des tâches qui pointent vers l'ancien SSD ; mode simulation par
  défaut, `-Appliquer` pour corriger, sauvegarde des originaux.

## [0.2.0] — 2026-11-27

Premier état conservé des scripts.

### Ajouté
- Copie du profil **Firefox** (mots de passe et favoris), sans écraser un profil existant.
- Instructions d'export CSV des mots de passe Chrome et Edge.

## [0.1.0] — 2026-11-27 (fichiers non conservés)

### Ajouté
- `1-export-ancien.ps1` : liste winget, liste complète des logiciels, profils Wi-Fi,
  imprimantes, lecteurs réseau, clé BitLocker.
- `2-restaurer-nouveau.ps1` : réinstallation winget, profils Wi-Fi, copie non destructive
  du Bureau, des Documents, Images, Musique, Vidéos, Favoris et Téléchargements, ancien
  AppData copié à côté.

[Non publié]: ../../compare/v1.2.1...HEAD
[1.2.1]: ../../compare/v1.2.0...v1.2.1
[1.2.0]: ../../compare/v1.1.1...v1.2.0
[1.1.1]: ../../compare/v1.1.0...v1.1.1
[1.1.0]: ../../compare/v1.0.0...v1.1.0
[1.0.0]: ../../compare/v0.5.0...v1.0.0
[0.5.0]: ../../compare/v0.4.0...v0.5.0
[0.4.0]: ../../compare/v0.3.0...v0.4.0
[0.3.0]: ../../compare/v0.2.0...v0.3.0
[0.2.0]: ../../releases/tag/v0.2.0
