# Publier GrenLink sur l'App Store

L'app se compile et s'envoie depuis GitHub (Mac de GitHub Actions) : pas besoin de Mac.
Les mêmes étapes que pour Project Salat, avec un autre identifiant.

## 1. Apple Developer / App Store Connect (une fois)

1. **Identifiant de l'app** : developer.apple.com > Certificates, Identifiers & Profiles > Identifiers > « + » > App IDs.
   Bundle ID : `app.grenos.grenlink` (ou un autre, à reporter dans `ios/project.yml`).
   Aucune capacité spéciale à cocher.
2. **Fiche de l'app** : appstoreconnect.apple.com > Apps > « + » > Nouvelle app, avec ce Bundle ID.
   Le nom « GrenLink » doit être libre sur l'App Store ; sinon, en choisir un autre (seul le nom affiché change).
3. **Clé API** : la même que pour Project Salat convient (accès « App Manager »).
4. **Team ID** : developer.apple.com > Membership (10 caractères).

## 2. Secrets GitHub (à coller toi-même)

Settings > Secrets and variables > Actions > New repository secret :

| Nom | Valeur |
|---|---|
| `APPLE_TEAM_ID` | Team ID |
| `ASC_KEY_ID` | Key ID de la clé API |
| `ASC_ISSUER_ID` | Issuer ID |
| `ASC_KEY_P8` | tout le contenu du fichier `.p8` |

## 3. Envoyer une version

GitHub > Actions > **iOS - Envoi vers TestFlight** > Run workflow.
Le numéro de build augmente tout seul. Après ~15 min de traitement, la version apparaît dans TestFlight.

## 4. Fiche App Store (dans App Store Connect)

- **Catégorie** : Utilitaires ; âge : 4+.
- **Confidentialité de l'app** : « Aucune donnée collectée » (tout reste sur le Wi-Fi, rien n'est envoyé à un serveur).
- **Politique de confidentialité** : une URL est obligatoire, même sans collecte. Une page simple suffit
  (« GrenLink ne collecte aucune donnée ; les fichiers vont directement d'un appareil à l'autre sur le réseau local »).
- **Captures d'écran** iPhone 6,9" (1320 × 2868) : depuis TestFlight sur ton iPhone (Recevoir, Envoyer, une réception).
- **Notes pour la vérification** (App Review) : expliquer qu'il faut deux appareils sur le même Wi-Fi —
  deux iPhone avec GrenLink, ou un iPhone et un ordinateur avec LocalSend (gratuit, Windows / macOS / Linux) —
  et que l'autorisation « Réseau local » sert à trouver ces appareils.
- **Chiffrement** : déjà déclaré dans l'app (`ITSAppUsesNonExemptEncryption = NO` : seulement du https standard).

## Ce qu'Apple vérifie souvent pour ce genre d'app

- La demande « Réseau local » doit dire à quoi elle sert : c'est le texte `NSLocalNetworkUsageDescription` de `project.yml`.
- Ne pas reprendre le nom, l'icône ni les captures d'une autre app (règle 4.1) : GrenLink a les siens.

## Réveiller le PC : l'autorisation « multicast » d'Apple

Le réveil envoie un « paquet magique » à tout le réseau (diffusion). iOS ne laisse une app diffuser
qu'avec l'autorisation **com.apple.developer.networking.multicast**, accordée sur demande :
developer.apple.com/contact/request/networking-multicast (expliquer : « réveiller un ordinateur
de la maison par Wake-on-LAN, et trouver les appareils du réseau local »).

Une fois accordée :
1. developer.apple.com › Identifiers › `app.grenos.grenlink` › cocher **Multicast Networking** ;
2. dans `ios/project.yml`, sous la cible, ajouter :
   ```yaml
   entitlements:
     path: GrenLink/GrenLink.entitlements
     properties:
       com.apple.developer.networking.multicast: true
   ```

Sans elle, l'app envoie le paquet directement à la dernière adresse du PC : ça marche tant que la
box se souvient du PC (souvent quelques minutes à quelques heures après la mise en veille).

## Claude Code sur le téléphone

Rien à faire côté App Store : c'est le PC qui fait tourner Claude Code. Sur le PC, une fois :
GrenLink › Claude Code sur le téléphone › allumer, puis « Connecter Claude Code… » (`claude auth login`).
Dans les notes pour la vérification d'Apple, le dire simplement : « l'onglet PC pilote un ordinateur
grenOS appairé (veille, réveil, écran) et peut afficher les discussions Claude Code qui tournent sur cet
ordinateur ; ces fonctions n'apparaissent qu'avec un PC grenOS appairé ». Apple refuse les fonctions
cachées à la vérification (règle 2.3.1) : mieux vaut tout annoncer.
