# Comparaison avec Occtax Mobile Android 2.8.1

La référence est le [tag 2.8.1](https://github.com/PnX-SI/gn_mobile_occtax/tree/2.8.1) et ses deux sous-modules. La comparaison repose sur la lecture de ces sources et la documentation Android. L’installation et les tests automatisés ont été vérifiés sur un iPhone 16. La comparaison directe avec l’APK et les essais de terrain restent à faire.

## Écrans

Les captures Android proviennent du guide du dépôt. Elles illustrent une version antérieure du parcours. Les captures iPhone proviennent de `FieldTrip.testOfflineSurvey` avec des données fictives. Suivant le code Android 2.8.1, le pointage précède les observateurs sur iPhone.

| Étape | Guide Android | iPhone |
| --- | --- | --- |
| Observateurs, jeu de données et date | <img src="../docs/images/occtax_input_step1.png" width="190" alt="Observateurs dans le guide"> | <img src="screenshots/observers.png" width="190" alt="Observateurs sur iPhone"> |
| Informations du taxon | <img src="../docs/images/occtax_input_step4.png" width="190" alt="Informations dans le guide"> | <img src="screenshots/information.png" width="190" alt="Informations sur iPhone"> |
| Dénombrement | <img src="../docs/images/occtax_input_counting_edit.png" width="190" alt="Dénombrement dans le guide"> | <img src="screenshots/count.png" width="190" alt="Dénombrement sur iPhone"> |
| Bilan | <img src="../docs/images/occtax_input_step6.png" width="190" alt="Bilan dans le guide"> | <img src="screenshots/summary.png" width="190" alt="Bilan sur iPhone"> |

## Vérifications

Le statut « vérifié » s’applique au scénario décrit. Les tests automatisés sont dans [OcctaxTests](OcctaxTests) et [OcctaxUITests](OcctaxUITests). Les [instructions de compilation](README.md) indiquent comment les relancer.

| Fonction | Scénario et résultat attendu | Statut |
| --- | --- | --- |
| Connexion | Charger la configuration mobile, se connecter et lire les référentiels avec le client Swift | Vérifié sur la démo |
| Isolation | Ouvrir un autre compte sans retrouver ses brouillons et empêcher la transmission de la session à une autre origine | Vérifié en tests unitaires |
| Accueil et préférences | Ouvrir les paramètres et changer l’affichage du zoom | Vérifié sur simulateur et iPhone 16 |
| Carte | Lire une tuile MBTiles, convertir une ordonnée TMS et retrouver l’identifiant du polygone contenant le point | Vérifié en tests unitaires et avec les fichiers de démonstration |
| Recherche | Appliquer une liste taxonomique, des termes combinés et des jokers, puis chercher sur tout TAXREF | Vérifié en tests unitaires |
| Formulaire | Contrôler les champs dynamiques, les valeurs par défaut et la sérialisation des données GeoNature | Vérifié sur cas de test |
| Saisie locale | Pointer la carte, sélectionner deux taxons, saisir leurs dénombrements, terminer et retrouver le relevé après relance | Vérifié sur simulateur et iPhone 16 |
| Envoi | Relire deux occurrences et leurs dénombrements, dont un avec média, dans le relevé distant | Vérifié sur la démo avec le code réseau Swift |
| Perte de réponse | Couper la réponse à la création, à la photo ou à chacune des deux occurrences. Rouvrir la base et vérifier qu’aucun POST incertain ne repart | Vérifié avec réponses simulées |
| Refus et reprise | Reprendre après un refus HTTP 422 sans renvoyer les étapes acceptées. Refuser une relecture incohérente | Vérifié avec réponses simulées |
| Compilation | Générer un IPA arm64 sans profil personnel et vérifier son intégrité | Vérifié en Release |
| Android | Exécuter `./gradlew test` | Bloqué avant exécution sur le Mac de test, environnement Java absent |
| Comparaison directe | Vérifier les écrans, erreurs, filtres, coordonnées et champs sur l’APK 2.8.1 et l’iPhone avec deux configurations identiques | Non testé |
| Terrain | Couper le réseau, refuser puis accorder la localisation et l’appareil photo, importer les cartes, redémarrer et envoyer au retour du réseau | Non testé sur appareil |
| Installation USB | Signer avec une équipe personnelle dans Xcode, installer, approuver le profil et ouvrir l’application | Vérifié sur iPhone 16, iOS 27.2.1 |
| AltStore Classic | Renouveler la signature AltStore Classic et mettre à jour sans perdre un brouillon avec photo | Non testé sur appareil |

## Essais complémentaires

- Les 11 tests unitaires et 2 tests d’interface ont réussi sur iPhone 16 physique sous iOS 27.2.1 et sur deux simulateurs, iPhone 17e sous iOS 26.5 et iPhone 18 Pro Max sous iOS 27.2. Sur l’appareil, la suite utilise une copie distincte avec des données fictives. Elle teste la saisie locale et la persistance sans solliciter la caméra, le GPS ou un serveur réel.
- La [démo GeoNature](https://demo.geonature.fr/) a renvoyé 691 281 taxons en 70 pages, 64 observateurs, 28 jeux de données, 317 zones et 37 champs additionnels. Ces volumes peuvent évoluer. Les essais de lecture et d’écriture ont utilisé les fonctions Swift depuis macOS, en dehors de l’interface iPhone. Les données fictives créées pour les essais ont été supprimées après relecture.
- Avec les [cartes de démonstration](https://geonature.fr/data/maps/), le lecteur a retourné la tuile de niveau 5, colonne 15, ligne 10 de `demo_scan.mbtiles`. La recherche spatiale a retrouvé la maille 620439 parmi 9 625 polygones de `mailles10.geojson`.

## Écarts connus

- L’URL et les identifiants sont regroupés à la connexion. Les sélecteurs de fichiers, les photos, les permissions et les gestes cartographiques utilisent les contrôles d’iOS.
- L’application vérifie la fraîcheur des référentiels au premier plan. La planification Android en arrière-plan n’est pas reproduite.
- Après une coupure, le client conserve les écritures confirmées. Si la création ou le transfert d’une photo reste incertain, [contrôler l’envoi dans GeoNature](README.md#préparer-puis-saisir-un-relevé) avant toute reprise.
- Avant une utilisation sur le terrain, vérifier aussi les mises à jour interrompues, les sessions expirées, les fichiers de carte invalides, les textes longs, les doubles appuis et les autorisations avec des comptes aux droits distincts.
