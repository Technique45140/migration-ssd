# Spécification de la version 1.1.0

Demande : « fais la 1.1.0 avec 2, 3, 4, 5, 6, 7 », en reprenant les propositions
d'amélioration faites après la 1.0.0 :

2. **Rapport de migration à remettre.** Un fichier HTML ou PDF qui reprend le récapitulatif :
   date, poste, ce qui a été restauré, ce qui reste à faire. Trace d'intervention pour le cabinet.
3. **Imprimantes et lecteurs réseau restaurés automatiquement.** Aujourd'hui seulement listés
   dans un CSV. Recréer les ports IP et remonter les lecteurs réseau, en laissant
   l'installation des pilotes à la main.
4. **Vérification de la copie.** Comparer le nombre et la taille des fichiers entre l'ancien et
   le nouveau disque, surtout pour Axisanté.
5. **Contrôle de l'espace disque avant copie.** Avertir si le nouveau SSD n'a pas la place.
6. **Version d'Axisanté vérifiée automatiquement.** Comparer la version des exécutables sur les
   deux disques et bloquer si elles diffèrent, au lieu de simplement demander de vérifier.
7. **Interface en fenêtre.** La version C (tableau de bord à cases à cocher : ancien SSD
   choisi dans une liste, cases par étape, journal, bouton lancer) avec le bouton
   « Tout restaurer » de la version D en haut, en C#.

Contraintes reprises des versions précédentes : rien n'est effacé sur l'ancien disque, les
fichiers déjà présents sur le nouveau ne sont pas écrasés (sauf Axisanté, après sauvegarde
protégée), l'utilisateur ciblé est l'utilisateur connecté, numéro de version unique et
notes de version tenues à jour.
