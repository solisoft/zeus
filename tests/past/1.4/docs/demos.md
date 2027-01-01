# Démos du site Zeus avec Soli 3.12

La [gravure](../www/content/soli.md#from-marble-to-ink) sert de premier exemple. Un visiteur peut déplacer la séparation entre deux images sans solliciter le serveur. Chaque comparaison demande au serveur un seul calcul sur des données connues.

## Démos existantes

Les six animations de [Demos](../www/content/demos.md) gardent leur comparaison interactive JavaScript et WebAssembly. Pour comparer aussi le serveur, proposer un bouton qui rejoue une scène fixe sur les deux machines. Le temps par image de l’animation reste distinct du temps de cette scène.

| Démo | Travail à reproduire | Contrôle du résultat | Particularité |
| --- | --- | --- | --- |
| [Gravure](../examples/engraving.zs) | Transformer les 420 × 260 niveaux de gris | Chaque octet de sortie | Déjà intégré. WebGPU facultatif |
| [Eau](../examples/ripples.zs) | Placer une goutte au centre, faire avancer la vague de 20 pas et dessiner | Hauteurs puis pixels | Deux tampons de hauteurs, remis à zéro avant chaque essai |
| [Poussière](../examples/dust.zs) | Déplacer les mêmes 150 000 grains sous une impulsion fixe | Positions et vitesses, puis luminosité | Mesurer séparément le mouvement et le dessin. Plusieurs grains peuvent toucher le même pixel |
| [Orage](../examples/storm.zs) | Calculer un ciel à un instant donné avec la même table de bruit et le même éclair | Pixels du ciel avant le tracé des branches dans le navigateur | Le calcul utilise les cœurs du processeur. Fixer la table aléatoire |
| [Temple](../examples/temple.zs) | Calculer une vue à angle et soleil fixes | Compter les pixels différents aux contours, selon le [test des démos](../tests/wasm/demos.mjs) | Distinguer WebGPU, Vulkan et repli sur le processeur lorsque le moteur est connu |
| [Réseau](../examples/network.zs) | Initialiser avec la graine 5, apprendre sur les mêmes lots de 256 pixels et peindre | Erreur après un nombre fixe de pas puis écart moyen entre images | Séparer apprentissage et dessin. Réinitialiser poids et état de l’optimiseur |
| [Scribe](../examples/writer/scribe.zs) | Reprendre le même début de texte et calculer la distribution du caractère suivant | Vérifier les probabilités avant tirage | Convertir les poids dans Zeus. Soli 3.12 refuse le paramètre `Int8[]` |

### Compatibilité vérifiée

Sur Linux, les six programmes des animations compilent avec Zeus 1.3.0 et `--lib`. Soli 3.12.0 charge cinq des six bibliothèques directement. Pour Scribe, un essai isolé a renvoyé les 128 probabilités du caractère suivant après lecture de `#`. Il faut séparer la fonction de calcul de son export pour le navigateur. Un fichier qui importe l’actuel `scribe.zs` réexporte aussi `write` et bloque le chargement dans Soli.

Dans le module partagé, garder `write` sans `export`. Le point d’entrée WebAssembly conserve sa signature publique. Le point d’entrée natif lit [scribe.bin](../www/public/js/zeus/scribe.bin) avec `File.read(...).bytes`, vérifie les 1 897 728 octets, puis décode 1 867 776 poids avec `Int8.from_bytes` et 7 488 échelles avec `Float32.from_bytes`. Seul le tableau final de probabilités traverse la frontière avec Soli.

Le chargement d’une bibliothèque ne valide pas ses calculs. Pour les sorties volumineuses, allouer les tableaux de travail dans Zeus et renvoyer un résultat compact. Le code de comparaison appelle les mêmes fonctions que l’animation.

## Exemples Soli à ajouter

La gravure couvre déjà le traitement d’images. Les sept exemples suivants complètent la sélection. Chaque exemple part d’une question que le visiteur peut modifier et montre les résultats avant les temps de calcul.

| Exemple | Interaction dans Soli | Calcul confié à Zeus | Vérification |
| --- | --- | --- | --- |
| Analyse de logs | Choisir une période et une route, lire les erreurs et les requêtes lentes | Parcourir un journal synthétique, compter les codes HTTP et calculer les percentiles de durée | Même nombre de requêtes et mêmes p50, p95 et p99 que Soli avec la même convention de rang |
| Analyse CSV | Sélectionner une colonne et regrouper les ventes par région | Lire les champs, filtrer et sommer les montants en centimes | Fichier témoin avec guillemets, virgules, sauts de ligne et cellules vides |
| Moteur de recherche | Saisir une requête sur les pages du site et ouvrir les passages trouvés | Indexer les termes puis classer les pages avec BM25 | Tester les termes absents, les égalités de score et les titres connus |
| Recherche vectorielle | Choisir un passage et retrouver les cinq plus proches | Comparer des vecteurs fournis avec le jeu de données par similarité cosinus | Comparer à un parcours exhaustif en Soli, définir le traitement du vecteur nul |
| Tableur | Modifier prix, quantité ou remise dans une feuille de ventes | Recalculer les lignes dépendantes et les totaux | Comparer le résultat à un recalcul complet, arrondir en centimes |
| Règles métier | Ajuster des seuils de remise et voir les commandes concernées | Appliquer une liste de règles prédéfinies à un lot | Montrer la règle retenue et vérifier les valeurs aux seuils |
| Simulation physique | Changer la gravité et le frottement, avancer d’un pas ou remettre à zéro | Mettre à jour positions et vitesses à pas fixe, prolonger [Marble dust](../examples/dust.zs) | Comparer les trajectoires après un nombre fixe de pas, avec une tolérance publiée |

## Ordre proposé

1. **Eau et logs** pour valider deux parcours. Le premier compare une scène dans le navigateur et sur le serveur. Le second compare Soli seul et Soli avec Zeus sur le même serveur. Commencer par 10 000 lignes synthétiques, puis mesurer le coût avant de proposer 100 000 et un million.
2. **Poussière, simulation, orage et temple** pour réutiliser les tableaux de positions et les outils de comparaison d’images. Afficher le moteur effectivement utilisé. Réserver le GPU aux boucles adaptées.
3. **CSV, tableur et règles métier** sur le même jeu de ventes fictives. Les résultats d’un exemple servent de données d’entrée au suivant.
4. **Recherche textuelle puis vectorielle** sur les mêmes passages de la documentation. Livrer les vecteurs avec leur provenance et leur méthode de génération pour reproduire le classement hors ligne.
5. **Réseau et Scribe** une fois les états initiaux reproductibles et les deux points d’entrée de Scribe séparés.

## Avant de publier chaque exemple

- Relier la démo depuis [Demos](../www/content/demos.md) et la section du langage qu’elle illustre. Garder la documentation publique en anglais. Montrer l’appel Soli et donner accès au fichier Zeus.
- Utiliser des données synthétiques ou celles du dépôt. Borner les tailles et les paramètres côté serveur. Les choix du visiteur ne déterminent jamais un chemin de fichier, du code à compiler ou une bibliothèque à charger.
- Décrire le travail mesuré, la taille et l’unité. Séparer chargement, calcul avec copies, réseau et affichage. Pour les mesures répétées, indiquer le nombre d’essais et la médiane après échauffement. Comparer les sorties avant d’afficher un gain.
- Tester les fonctions sur un petit cas connu, puis la parité sur les données de démonstration. Tester la page avec et sans accélération, au clavier, sur mobile et après navigation interne. Une option absente ne doit pas bloquer les autres.
- Compiler la bibliothèque native dans la CI et sur le serveur de déploiement. Vérifier les fichiers WebAssembly servis, le chargement avec Soli 3.12 et la réponse du serveur avant la bascule. Conserver la possibilité de revenir à une version antérieure.
