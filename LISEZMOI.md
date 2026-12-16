# GrenLink

Envoyer des fichiers, des photos et des messages entre les appareils d'un même
Wi-Fi : iPhone, iPad, ordinateur grenOS, et tout appareil qui parle le
protocole ouvert LocalSend v2. Rien ne passe par Internet, aucun compte.

## L'app iPhone (`ios/`)

SwiftUI, iOS 17 et plus (Liquid Glass sur iOS 26).

| Écran | Ce qu'il fait |
|---|---|
| **Recevoir** | le nom de l'appareil, son adresse, « Accepter sans demander », les reçus récents (aperçu, partage, suppression) |
| **Envoyer** | choisir des fichiers, des photos, un texte ou le presse-papier, puis toucher un appareil trouvé sur le Wi-Fi |
| **Réglages** | le nom, la réception, le thème, l'ouverture du dossier « Reçus » dans Fichiers |

Les fichiers reçus vont dans **Fichiers › Sur mon iPhone › GrenLink › Reçus**.

### Comment ça parle

- Le téléphone écoute en http sur le port **53317** tant que l'app est ouverte
  (`Core/HTTPServer.swift`).
- Pour trouver les autres, il interroge chaque adresse de son réseau /24
  (`POST /api/localsend/v2/register`, en https et en http à la fois) :
  pas de multidiffusion, qui demanderait une autorisation spéciale d'Apple.
- Un envoi : `prepare-upload` (l'autre accepte ou refuse), puis un `upload`
  par fichier, en flux, sans tout charger en mémoire.

## Construire

Pas besoin de Mac : la CI (`.github/workflows/ios.yml`) génère le projet avec
XcodeGen et compile sur un Mac de GitHub à chaque envoi dans `ios/`.

Publier sur l'App Store : voir [`ios/PUBLIER.md`](ios/PUBLIER.md).
