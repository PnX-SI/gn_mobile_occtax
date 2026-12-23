# Occtax Mobile sur iPhone

Ce client SwiftUI pour iPhone reprend le parcours d’Occtax Mobile Android 2.8.1. Il utilise l’URL GeoNature et la configuration mobile du serveur. Aucun service supplémentaire n’est requis. Consulter [les résultats et limites des essais](PARITY.md) avant une sortie.

## Compiler

Ouvrir `ios/Occtax.xcodeproj` dans Xcode, sélectionner le schéma **Occtax** et un simulateur iPhone. Le projet utilise les groupes synchronisés de Xcode 16 ou ultérieur. Il a été testé avec Xcode 27.3. La cible minimale est iOS 17. Aucun paquet tiers à télécharger.

Depuis la racine du dépôt, sur un Mac avec le simulateur correspondant installé, lancer les tests avec les commandes suivantes. Adapter le nom du simulateur à la sortie de `simctl`.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcrun simctl list devices available
xcodebuild -project ios/Occtax.xcodeproj -scheme Occtax \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  -parallel-testing-enabled NO test
```

Le parcours d’interface utilise des données fictives isolées en configuration Debug. Les tests réseau interceptent les requêtes. Les essais réels doivent cibler une instance réservée aux tests, par exemple la [démo de GeoNature](https://demo.geonature.fr/). Ne pas y saisir de données personnelles ou de localisations sensibles.

## Essayer sur un iPhone

### Installation en USB avec Xcode

1. Dans **Xcode > Settings > Apple Accounts**, ajouter son compte Apple. Brancher et déverrouiller l’iPhone, puis confirmer le jumelage sur les deux appareils.
2. Sur l’iPhone, activer le [mode développeur](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device) dans **Réglages > Confidentialité et sécurité**. Après redémarrage, confirmer l’activation.
3. Dans Xcode, sélectionner la cible **Occtax** puis **Signing & Capabilities**. Choisir son équipe personnelle et un identifiant de paquet disponible. Garder ces réglages personnels hors des contributions. Sélectionner l’iPhone comme destination et lancer **Product > Run**.
4. Si iOS bloque le premier lancement, vérifier le compte proposé dans **Réglages > Général > VPN et gestion de l’appareil** et approuver uniquement son propre profil. Relancer l’application.
5. Avec une équipe personnelle, relancer la compilation avant l’expiration du profil en conservant le même compte et le même identifiant de paquet. Consulter les [limites du compte gratuit](https://developer.apple.com/support/compare-memberships/).

### Installation d’un IPA avec AltStore Classic

Pour créer l’archive de test depuis la racine du dépôt, exécuter `./ios/build-ipa.sh`. Le script compile en Release pour iPhone, vérifie l’architecture et l’archive, puis affiche la somme SHA-256 du fichier `ios/build/Occtax.ipa`.

1. Installer [AltServer et AltStore Classic](https://faq.altstore.io/altstore-classic/how-to-install-altstore-macos) en suivant les consignes officielles sur son ordinateur et son iPhone.
2. Transférer l’IPA dans Fichiers. Dans AltStore Classic, ouvrir **My Apps**, toucher **+** et sélectionner le fichier. Chaque testeur signe sa propre copie.
3. Avec un compte gratuit, [renouveler la signature avant sept jours](https://faq.altstore.io/altstore-classic/your-altstore). AltServer doit être accessible par USB ou sur le même réseau Wi-Fi. Une signature expirée empêche l’ouverture de l’application.
4. Avant une sortie, vérifier la date d’expiration et ouvrir l’application en mode avion. Renouveler ou mettre à jour avec le même compte et le même identifiant. Ne pas désinstaller l’application contenant des relevés en attente.

## Préparer puis saisir un relevé

1. Renseigner l’URL HTTPS de GeoNature, sans ajouter `/api`, puis se connecter. La première synchronisation charge TAXREF par pages. Prévoir du réseau et de l’espace pour la base et les cartes.
2. Dans **Menu > Paramètres**, définir les observateurs et le jeu de données. Importer les [fichiers de démonstration](https://geonature.fr/data/maps/) ou les cartes de son instance depuis Fichiers. Sélectionner le fond raster MBTiles et, si nécessaire, la couche de polygones GeoJSON avec identifiant de maille. Tester le fond au bon niveau de zoom avant de couper le réseau.
3. Toucher **+**, localiser le point sur la carte, le déplacer si nécessaire et valider les observateurs, le jeu de données et la date. La sélection du taxon tient compte de la liste affectée au jeu de données.
4. Renseigner les informations, les dénombrements et les photos. Répéter avec **+** dans le bilan. Appuyer longuement pour accéder aux actions de suppression. **Terminer** place le relevé dans la file d’envoi.
5. Avec le réseau, utiliser l’icône d’envoi de l’accueil. **Mettre à jour les données** dans le menu recharge les référentiels. Ces actions sont distinctes.
6. Si un relevé porte la mention **À vérifier**, l’ouvrir et vérifier l’occurrence sur le serveur lorsque l’action est disponible. Si une réponse de création ou de photo manque, demander à l’administrateur de vérifier la présence de l’écriture. Ne jamais confirmer son absence sans ce contrôle.

## Publication officielle

La décision de publier revient à PnX-SI. L’organisme éditeur peut [demander une exonération de la cotisation Apple Developer Program](https://developer.apple.com/help/account/membership/fee-waivers/) s’il remplit les conditions applicables, notamment aux organismes publics et aux associations à but non lucratif. Apple examine la demande. L’éligibilité doit être reconfirmée chaque année.

Avant publication, définir l’équipe Apple et l’identifiant officiels, valider la signature sur appareil et revoir les déclarations de confidentialité selon les traitements de l’instance GeoNature et les fournisseurs de cartes. La [licence du dépôt](../LICENSE) s’applique.
