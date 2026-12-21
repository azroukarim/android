# Streamplayer - build 5.3.141

APK de production pour boîtier TV, Android TV, Google TV, Fire TV, téléphones,

tablettes et Windows Subsystem for Android (WSA). Le moteur VLC a été remplacé

par FFmpeg/libmpv.

## Téléchargement

| Fichier | Architecture |

| --- | --- |

| [`Streamplayer_v5.3.141_arm32.apk`](https://github.com/azroukarim/android/raw/main/Streamplayer_v5.3.141_arm32.apk) | `armeabi-v7a` (boîtiers TV 32 bits) |

| [`Streamplayer_v5.3.141_arm64.apk`](https://github.com/azroukarim/android/raw/main/Streamplayer_v5.3.141_arm64.apk) | `arm64-v8a` (téléphones/tablettes et TV 64 bits) |

| [`Streamplayer_v5.3.141_x86_64.apk`](https://github.com/azroukarim/android/raw/main/Streamplayer_v5.3.141_x86_64.apk) | `x86_64` (émulateurs / WSA / TV x86) |

## Mise à jour automatique

L'application lit :

```

https://raw.githubusercontent.com/azroukarim/android/main/version.json

```

`version.json` contient la version, les notes et le SHA-256 de chaque APK.

Les sommes sont aussi disponibles dans `SHA256SUMS`.

## Panneau d'activation

**https://azroukarim.github.io/android/**

Panneau statique connecté à Supabase (authentification administrateur + RLS).

Durées rapides disponibles : **2 heures**, **24 heures**, **12 mois**,

**jusqu'à 2200** ou **illimité**. Voir `docs/README.md` pour l'installation et

les policies SQL.

## Activation

L'application vérifie la licence **à chaque ouverture** auprès de Supabase.

Si le boîtier n'est pas autorisé, l'écran d'activation s'affiche aux couleurs de

l'application avec :

- un **QR code WhatsApp** (`+212 670 965 351`) pour contacter le propriétaire ;

- **un seul identifiant affiché** : la **MAC dérivée de l'`ANDROID_ID`**

  (format `AA:BB:CC:DD:EE:FF`). C'est celle qui change après une remise à zéro

  du boîtier ; les vraies MAC et l'`ANDROID_ID` restent envoyées au serveur

  comme secours pour les anciennes licences, mais ne sont plus affichées.

L'administrateur ajoute cet identifiant dans Supabase (ou via le panneau) :

- Table : `licenses`

- Colonne : `device_fingerprint`

- `is_active` : `true`

- `expires_at` (optionnel) : date d'expiration de l'activation

L'écran **Playlist** affiche la durée restante

(`Activation : 364 jours restants`, `Activation : 2 h restantes`, ou

`illimitée` si `expires_at` est vide).

## Envoi de playlists à distance

Le panneau **https://azroukarim.github.io/android/** permet d'envoyer un

serveur **Xtream**, un lien **M3U** ou un portail **MAG / Stalker** à un boîtier

précis :

1. Exécuter une fois `docs/REMOTE_PLAYLISTS.sql` dans Supabase → SQL Editor.

2. Sur le boîtier : **Compte** affiche l'**Identifiant** (MAC) et la

   **Clé appareil** (6 chiffres).

3. Dans le panneau : section **Envoyer une playlist à distance**, saisir la MAC,

   la clé et le serveur.

4. Le boîtier importe et active la playlist à son prochain démarrage (ou via

   **Compte → Recevoir une playlist**).

### Portail isolé du boîtier

**https://azroukarim.github.io/android/device.html**

Le client y saisit uniquement **MAC + Device Key** (affichées sur le boîtier).

Il voit tous les serveurs Xtream / M3U / MAG déjà configurés dans l’application

(badge **Boîtier**, remontés automatiquement) et ceux poussés depuis le panneau

administrateur (badge **Panneau**). Il peut **modifier et supprimer tous les

serveurs**, quelle que soit leur origine, en ajouter et renvoyer ceux du panneau.

La **Device Key peut aussi être changée** depuis cette page ; le boîtier adopte

la nouvelle clé au prochain démarrage. Un clic sur l’**Identifiant MAC** dans le

panneau administrateur ouvre directement la page du boîtier concerné. Les

identifiants Xtream restent masqués jusqu'à un clic explicite. Voir

`docs/README.md`, section 6.

### Identité dans le gestionnaire local

Le gestionnaire ouvert depuis le QR code (`http://192.168.0.95:8089`) affiche

désormais, en haut de page, **l'adresse locale**, la **MAC Address** et la

**Device Key** du boîtier, avec des boutons **Copier** et un lien direct vers le

portail isolé. La même paire apparaît dans l'application, à côté du QR code,

dans **Changer la liste → QR / gestion Web**.

## Nouveautés 5.3.141

- **Transitions fluides entre les écrans.** Chaque ouverture de page passe en
  fondu avec un léger glissement et un très discret zoom ; l'écran précédent
  recule doucement.
- **Animations dans les listes et panneaux.** Les bouquets, chaînes, films,
  séries, résultats de recherche et le formulaire de configuration
  apparaissent en fondu/glissement ; les lignes et boutons sélectionnés
  s'animent au focus.
- **Lecteur.** Les bandeaux haut et bas glissent et s'estompent à l'affichage
  et à la disparition des contrôles ; le panneau des chaînes glisse depuis la
  gauche (et s'anime au passage bouquets ↔ chaînes), le panneau des réglages
  depuis la droite.
- **Bandeau d'informations TV ajusté.** Sur les boîtiers TV, le nom de la
  chaîne et le logo sont agrandis et les marges resserrées pour un bandeau
  compact et lisible.
- Mouvements adoucis sur TV et respect du réglage système « supprimer les
  animations ». Aucun changement de lecture.

## Nouveautés 5.3.140

- **Bandeau d'informations repensé (Live).** Le nom de la chaîne est en haut à
  gauche et le logo juste en dessous. À droite : la ville, la météo
  d'aujourd'hui puis de demain, et la qualité d'image en dessous. Le compteur
  « 1 / 71 » reste uniquement en haut à droite de l'écran, l'état « LECTURE »
  est retiré.
- **Touches plus compactes et centrées.** La rangée du bas n'affiche plus que
  les symboles et les deux boutons AUDIO/SUBS et ÉCRAN, sans BACK/SORTIR.
  Sur téléphone, tout le bandeau est réduit pour ne plus couvrir la moitié de
  l'image ; WSA et les boîtiers TV gardent le grand format.
- **Bouton ÉCRAN direct.** Chaque appui passe au mode d'affichage suivant, sans
  menu déroulant.
- **Panneau des chaînes.** Les boutons CH−/CH+ et BACK sont retirés. En
  rouvrant la liste, elle se place directement sur la chaîne en cours, au
  centre, sur tous les appareils.
- Aucun changement de lecture.

## Nouveautés 5.3.139

- **Listes « En direct » lisibles sur téléphone.** En paysage sur un
  téléphone, les listes de bouquets et de chaînes affichent désormais moins de
  lignes, avec un interligne fixe : les noms, drapeaux et emoji ne se
  chevauchent plus.
- Aucun changement de lecture.

## Nouveautés 5.3.138

- **Changement de serveur instantané.** Sélectionner une playlist vérifie
  seulement le compte et ouvre Home tout de suite. Le catalogue se met à jour
  en arrière-plan, sans écran d'attente ni logo qui tourne.
- **Cache local des chaînes.** Chaque playlist garde sa dernière liste de
  chaînes sur le boîtier : « En direct » s'ouvre immédiatement avec les
  catégories et les chaînes déjà connues, puis se rafraîchit discrètement.
- **Plus de blocage au démarrage.** L'ancienne attente avant « En direct » est
  supprimée ; un petit indicateur en haut à droite montre l'actualisation en
  cours sans bloquer la navigation.
- **Actualisation une fois par 24 h.** Les installations existantes passent
  automatiquement du mode « à chaque démarrage » au mode quotidien. Le réglage
  reste modifiable et le bouton « Actualiser maintenant » est inchangé.
- **M3U : réutilisation de la base locale.** Un changement de playlist ou un
  redémarrage ne retélécharge plus toute la liste M3U ; seul le premier import
  (ou une actualisation manuelle) télécharge le fichier.
- Aucun changement de lecture.

## Nouveautés 5.3.137

- **Comptes de sous-titres retirés.** Les identifiants OpenSubtitles et SubDL
  qui étaient intégrés aux versions précédentes ne font plus partie de
  l'application.
- **Nettoyage automatique.** À la première ouverture, les identifiants
  éventuellement enregistrés sur le boîtier sont effacés une fois. Les
  préférences de langue et de téléchargement automatique sont conservées.
- **Page `/subtitles` protégée.** Les clés API, le nom d'utilisateur et le mot
  de passe ne sont plus renvoyés au navigateur. Les champs apparaissent vides
  avec la mention « Saved - leave blank to keep » ; un bouton permet de
  supprimer les comptes enregistrés.
- **Important :** ces identifiants ont été publiés dans les anciennes versions.
  Changez le mot de passe OpenSubtitles et régénérez la clé SubDL.

## Nouveautés 5.3.136

- **En-tête des Paramètres plus compact.** Le bouton retour, le titre et la
  version tiennent maintenant sur une seule ligne, alignée sur les tuiles.
  L'écran gagne de la place pour les réglages, sur TV et sur WSA.
- Aucun changement de lecture.

## Nouveautés 5.3.135

- **Mise à jour automatique réparée.** Sur certains boîtiers TV, le
  téléchargement de l'APK échouait immédiatement car le dossier temporaire
  n'était plus accessible. L'application utilise maintenant directement le
  cache natif Android : une mise à jour ne peut plus être bloquée par un
  composant de fichiers.
- **Accès fichiers restauré.** La dépendance `path_provider_android` est
  épinglée sur son implémentation native, ce qui rétablit aussi l'import M3U
  et le catalogue.
- Le réglage **Contenu adulte** de la 5.3.134 reste inchangé.

## Nouveautés 5.3.134

- **Réglage du contenu adulte.** Dans **Paramètres → CONTENU ADULTE**, un menu
  permet d'afficher ou de masquer les catégories et chaînes adultes (+18/XXX)
  présentes sur le serveur. Le contenu est masqué par défaut et le choix est
  conservé sur l'appareil.
- La détection couvre les libellés adultes en français, anglais, espagnol et
  arabe, ainsi que les notations 18+ / +18.

## Nouveautés 5.3.133

- **Thème web local aligné.** Le panneau web local reprend le thème graphique du site
  publié (couleurs, polices, cartes, boutons) pour rester cohérent avec l'expérience utilisateur.

## Nouveautés 5.3.132

- **Enregistrement automatique des liens Xtream.** Dans le panneau web
  Playlists, un lien M3U contenant username et password est enregistre
  directement comme compte Xtream : plus besoin de cliquer sur
  "Use as Xtream account" puis "Save playlist".
- Les playlists converties sont stockees en type Xtream, l'application les
  charge via l'API rapide et le changement de liste conserve le controle
  serveur verifie avant bascule.

## Nouveautés 5.3.131

- **Vérification du serveur avant le changement de playlist.** En touchant
  « Lire cette playlist », l'application teste la connexion et la date
  d'expiration : un serveur injoignable ou un abonnement expiré affiche une
  alerte et la playlist actuelle reste active.
- **Actualisation immédiate après le choix.** Si le serveur répond, les chaînes
  sont téléchargées avec le logo animé, puis l'accueil s'ouvre. Les films et
  séries continuent de se charger en arrière-plan.
- Le serveur déjà actif est aussi actualisé lorsqu'on le sélectionne à nouveau.

## Nouveautés 5.3.130

- **Boutons « Regarder » et « Recherche » retirés** de la fiche de chaîne en
  direct. La lecture reste accessible en touchant directement la chaîne dans la
  liste, et l'espace libéré profite au programme en cours (EPG).

## Nouveautés 5.3.129

- **Écran d'attente « En direct » corrigé.** Pendant l'actualisation des chaînes,
  toucher la tuile « En direct » affiche maintenant le logo animé et désactive
  tous les boutons jusqu'à la fin de la mise à jour, puis la liste des bouquets
  s'ouvre automatiquement. L'attente s'affiche aussi lorsque les chaînes ne sont
  pas encore prêtes, même si l'actualisation démarre juste après l'appui.

## Nouveautés 5.3.128

- **L'interface ne se fige plus au démarrage.** Le catalogue complet (chaînes,
  films, séries) était décodé sur le fil principal : avec une grosse playlist
  Xtream (jusqu'à 90 Mo de JSON et plus de 200 000 films), l'écran restait
  bloqué plusieurs secondes et aucun appui ne répondait jusqu'à la fin du
  chargement. Le décodage et la conversion des éléments se font maintenant dans
  un isolate en arrière-plan, pour Xtream comme pour les portails MAG/MAC.
  L'actualisation continue en tâche de fond, l'indicateur reste dans l'en-tête
  et l'application répond immédiatement.
- **Écran d'attente « En direct ».** Pendant l'actualisation, toucher la tuile
  « En direct » affiche un logo animé qui désactive tous les boutons jusqu'à la
  fin de la mise à jour des chaînes, puis la liste des bouquets s'ouvre
  automatiquement.
- **Nom de l'application en haut à gauche** de l'écran d'accueil.

## Nouveautés 5.3.126

- **Installation corrigée sur téléphone et TV Box** : les APK publiés sous

  `5.3.125` étaient en réalité des builds `5.3.123` avec des `versionCode`

  supérieurs (7747 / 8747 / 10747). Android refusait donc la mise à jour.

  Les APK `5.3.126` sont de vrais builds de cette version, avec des

  `versionCode` plus élevés.

- **Correction WSA conservée** : la fenêtre d'analyse du démultiplexeur est

  appliquée une seule fois à l'initialisation de libmpv, ce qui évite le gel

  et l'ANR à l'ouverture d'une chaîne sous Windows Subsystem for Android.

## Nouveautés 5.3.125

- **WSA : plus de gel à l'ouverture d'une chaîne** : `demuxer-lavf-analyzeduration`

  est maintenant appliqué une seule fois à l'initialisation de libmpv. Le

  modifier pendant qu'une vidéo est déjà ouverte bloquait le thread principal

  (`mpv_set_property_string`) sous Windows Subsystem for Android et provoquait

  un ANR. Le moteur FFmpeg/libmpv et les autres plateformes sont inchangés.

## Nouveautés 5.3.124

- **Version de maintenance** : numéro porté à `5.3.124` (`versionCode 6748`) sans modification fonctionnelle. Le moteur FFmpeg/libmpv, la correction du spinner de buffering et la compatibilité boîtier TV / Android TV / Google TV / WSA de la 5.3.123 restent inchangés.

## Nouveautés 5.3.123

- **FFmpeg/libmpv remplace VLC** : l'ancien moteur libVLC est retiré du code et

  des APK (plus de `libvlc.so`). L'option « VLC » des réglages devient

  « FFmpeg » et utilise le même noyau media_kit que MPV, sans écran noir lors

  du changement de `format d image`.

- **Spinner de buffering corrigé** sur VLC/FFmpeg et MPV : l'indicateur

  disparaît dès que des images arrivent réellement, même si le moteur continue

  d'annoncer « buffering ».

- **Cible explicite des boîtiers TV, Android TV, Google TV et WSA** : les trois

  APK (`arm32`, `arm64`, `x86_64`) et la page de téléchargement mentionnent

  désormais ces plateformes.

## Nouveautés 5.3.85

- **Portail isolé `device.html`** : accès par MAC + Device Key uniquement. Il

  affiche les serveurs déjà configurés dans l'application (« Boîtier ») et ceux

  du panneau (« Panneau »), et permet de **modifier ou supprimer les uns comme

  les autres**, d'en ajouter et de renvoyer ceux du panneau. Les identifiants

  Xtream restent masqués jusqu'à un clic explicite.

- **Identité dans le gestionnaire local** : la MAC et la Device Key sont

  affichées à côté de `http://192.168.0.95:8089`, et également à côté du QR code

  dans **Changer la liste**.

- **Clé appareil à 6 chiffres** : dérivée elle aussi de l'`ANDROID_ID`, affichée

  sur l'écran d'activation et dans **Compte**. Elle change uniquement après une

  remise à zéro, comme la MAC dérivée.

- **Envoi de playlist à distance** : le panneau web pousse un serveur Xtream,

  un lien M3U ou un portail MAG vers un boîtier identifié par sa MAC + sa clé.

  Le boîtier importe la playlist au démarrage et marque l'envoi comme livré.

- **Écran d'activation épuré** : un seul identifiant visible, la MAC dérivée

  qui change après chaque formatage du boîtier. Les autres candidats restent

  transmis au serveur pour ne pas casser les licences existantes.

- **Identifiant stable au format MAC**, dérivé de l'`ANDROID_ID` : il survit aux

  mises à jour, à l'effacement des données et aux réinstallations ; il ne change

  qu'après une remise à zéro du boîtier.

- **Expiration vérifiée avec l'heure du serveur** : un licenciement de 2 heures

  s'arrête vraiment après 2 heures, même si le boîtier est hors ligne.

- **Protection contre le recul de l'horloge** : un retour de plus de 6 heures

  invalide le cache local.

- Tolérance hors ligne ramenée de 7 à **3 jours**.

- Durées courtes affichées en **heures et minutes**.

- Panneau d'activation : durées rapides **2 h / 24 h / 12 mois / 2200 /

  illimité**, aussi bien à l'ajout que sur chaque ligne existante.

## Nouveautés 5.3.77

- Ajout de playlist à la télécommande : DOWN depuis le dernier champ atteint

  **Enregistrer**, le clavier tactile se masque sans perdre le focus, OK

  sauvegarde l'abonnement et reste sur la liste des playlists.

- DOWN depuis un sélecteur de mode (M3U / Xtream / MAG) ouvre directement le

  premier champ du formulaire.

## Nouveautés 5.3.76

- Écran d'activation aux couleurs de l'application (fond, carte rouge, accents)

  avec QR code WhatsApp du propriétaire.

- Jours d'activation restants affichés dans l'écran Playlist.

- Vérification de la licence en ligne à chaque ouverture (plus de blocage lié

  au cache local).

- Épisodes Stalker / portails restream affichés et lisibles.

- Barre de seek du lecteur : pas de 30 s (boutons ±10 s conservés).

