# Panneau d'activation Streamplayer

Panneau statique (HTML/JS) hébergé par GitHub Pages et connecté à Supabase.

## 1. Créer le compte administrateur

Dans Supabase :

1. **Authentication → Users → Add user**
2. Email : `mohammedridaeltaoilib@gmail.com`
3. Choisissez un mot de passe et cochez **Auto Confirm User**.

## 2. Créer la table des administrateurs et les policies

Dans **SQL Editor**, exécutez :

```sql
create table if not exists public.admins (
  user_id uuid primary key references auth.users(id) on delete cascade,
  email text,
  created_at timestamptz not null default now()
);

alter table public.admins enable row level security;

drop policy if exists "admins can read themselves" on public.admins;
create policy "admins can read themselves"
  on public.admins for select
  to authenticated
  using (user_id = auth.uid());

create or replace function public.is_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.admins where user_id = auth.uid()
  );
$$;

revoke all on function public.is_admin() from public;
grant execute on function public.is_admin() to authenticated;

drop policy if exists "admins read licenses" on public.licenses;
create policy "admins read licenses" on public.licenses
  for select to authenticated using (public.is_admin());

drop policy if exists "admins insert licenses" on public.licenses;
create policy "admins insert licenses" on public.licenses
  for insert to authenticated with check (public.is_admin());

drop policy if exists "admins update licenses" on public.licenses;
create policy "admins update licenses" on public.licenses
  for update to authenticated
  using (public.is_admin())
  with check (public.is_admin());

drop policy if exists "admins delete licenses" on public.licenses;
create policy "admins delete licenses" on public.licenses
  for delete to authenticated using (public.is_admin());

insert into public.admins (user_id, email)
select id, email
from auth.users
where email = 'mohammedridaeltaoilib@gmail.com'
on conflict (user_id) do nothing;
```

## 3. Activer GitHub Pages

Dépôt `azroukarim/android` :

1. **Settings → Pages**
2. Source : **Deploy from a branch**
3. Branche : `main`, dossier : `/docs`
4. **Save**

Le panneau sera disponible à :

```
https://azroukarim.github.io/android/
```

## 4. Utilisation

- Connectez-vous avec l'email/mot de passe administrateur.
- Ajoutez la MAC ou l'ANDROID_ID affiché par l'application (le client peut
  aussi envoyer le QR code WhatsApp affiché sur l'écran d'activation).
- `Activer` / `Désactiver` contrôle l'accès du boîtier.
- Renseignez `expires_at` pour une activation limitée dans le temps : l'écran
  Playlist du boîtier affiche alors les jours restants. Laissez la colonne vide
  pour une activation illimitée.
- Durées rapides : sur le formulaire d'ajout comme dans la liste, choisissez
  `+ 2 heures`, `+ 24 heures`, `+ 12 mois`, `Jusqu'à 2200` ou `Illimité`.
  Les durées s'ajoutent à la date existante si elle est encore dans le futur,
  donc « + 2 heures » prolonge un abonnement au lieu de le raccourcir.
- **Modifier** ouvre une fenêtre avec tous les champs de la licence
  (`device_fingerprint`, `license_key`, notes, date d'activation, expiration,
  actif/inactif) ; l'enregistrement met à jour la ligne en conservant son `id`.
- La table affiche les colonnes **Activation** et **Expiration** côte à côte.
- La suppression est définitive.

## 5. Envoi de playlists à distance

1. Exécutez `docs/REMOTE_PLAYLISTS.sql` dans **SQL Editor** (une seule fois).
2. Sur le boîtier, ouvrez **Compte** : notez l'**Identifiant** (MAC dérivée) et
   la **Clé appareil** (6 chiffres).
3. Dans le panneau, section **Envoyer une playlist à distance**, saisissez ces
   deux valeurs et le serveur :
   - **Xtream** : URL du serveur + utilisateur + mot de passe (ou collez un lien
     `get.php?...` complet dans le champ URL) ;
   - **M3U** : lien complet de la playlist ;
   - **MAG / Stalker** : URL du portail + MAC `00:1A:79:…`.
4. Le boîtier importe la playlist à son prochain démarrage, l'active et
   l'affiche sur l'écran Home. La ligne passe à **Livrée** ; **Renvoyer** remet
   l'envoi en attente.

La table `remote_playlists` est protégée par RLS (admin uniquement). Le boîtier
ne peut lire que ses propres lignes, avec le couple MAC + Clé appareil exact,
via les fonctions `pull_remote_playlists` et `ack_remote_playlist`.

## 6. Portail isolé du boîtier (`device.html`)

URL : **https://azroukarim.github.io/android/device.html**

Page autonome pour le client : elle n'affiche aucun serveur tant que l'utilisateur
n'a pas saisi la **MAC** et la **Device Key** du boîtier. Aucun mot de passe
supplémentaire n'est demandé.

1. Le client ouvre `device.html`, saisit la MAC et la clé à 6 chiffres affichées
   sur le boîtier (écran d'activation, « Compte » ou gestionnaire local).
2. Il voit alors **tous les serveurs Xtream / M3U / MAG déjà configurés dans
   l’application** (badge `Boîtier`) ainsi que ceux envoyés depuis le panneau
   administrateur (badge `Panneau`). La remontée des serveurs locaux se fait au
   démarrage de l’application et après chaque ajout, modification ou suppression.
3. Il peut **modifier** et **supprimer n’importe quel serveur**, qu’il vienne du
   panneau ou du boîtier. Le mot de passe Xtream reste masqué jusqu’à un clic sur
   « Voir mot de passe ». Il peut aussi ajouter un serveur et renvoyer ceux du
   panneau.
4. Pour un serveur `Panneau`, la modification le remet en attente de livraison.
   Pour un serveur `Boîtier`, la commande est appliquée au prochain démarrage de
   l’application ou via **Compte → Recevoir une playlist** ; la ligne affiche
   alors « En attente du boîtier ».
5. La **Device Key peut être changée** depuis cette page : le portail vérifie
   l’ancienne clé, met à jour les serveurs et les commandes en attente, et le
   boîtier adopte la nouvelle clé au prochain démarrage. Les téléphones qui
   saisissent encore l’ancienne clé voient quand même les serveurs : la clé est
   résolue automatiquement vers la clé courante.
6. Dans le panneau administrateur, un clic sur l’**Identifiant MAC** ouvre cette
   page directement pour le boîtier concerné (la clé est récupérée depuis
   Supabase ; si elle est inconnue, elle est demandée sur la page).

Les fonctions `device_portal_*` vérifient la paire MAC + clé à chaque appel. Sans
ces deux valeurs, ni la liste ni les identifiants ne sont accessibles. La fonction
`device_report_servers` est appelée par l’application (avec la clé publishable)
pour remplacer la liste des serveurs remontés par le boîtier.

## 7. Rétablir un boîtier après réinstallation (nouveau MAC)

Après une réinitialisation d’usine, l’application calcule un nouveau MAC et une
nouvelle Device Key. Pour retrouver la licence et les serveurs de l’ancien
boîtier :

1. Exécutez `docs/DEVICE_TRANSFER.sql` dans **SQL Editor** (une seule fois).
2. Dans le panneau administrateur, ouvrez le menu **Actions** de l’ancien
   boîtier et choisissez **Transférer vers un nouveau MAC**. Si l’ancien
   identifiant n’apparaît plus dans la liste, utilisez le bouton
   **Transférer** au-dessus du tableau et saisissez-le à la main.
3. Saisissez le **nouveau MAC** et la **nouvelle Device Key** affichés par
   l’application (écran d’activation ou **Compte**), puis confirmez.
4. Redémarrez l’application du boîtier, ou utilisez
   **Compte → Recevoir une playlist**.

Le transfert :

- déplace ou fusionne la licence vers le nouveau MAC (une licence illimitée
  reste illimitée) ;
- transforme les serveurs locaux de l’ancien boîtier en envois en attente pour
  le nouveau, afin qu’ils soient réimportés au démarrage ;
- déplace les envois du panneau et les remet en attente ;
- aligne la nouvelle Device Key sur les envois du nouveau MAC (aucun override
  n’est créé : le boîtier garde la clé qu’il affiche) ;
- annule les commandes en attente de l’ancienne installation (leurs `local_id`
  ne sont plus valides) ;
- conserve les anciennes lignes `device_servers` comme sauvegarde.

> Ne pas utiliser **Modifier** pour changer le `device_fingerprint` lors d’un
> transfert : cette action ne met à jour que la table `licenses` et ne déplace
> pas les serveurs. Utilisez toujours **Transférer vers un nouveau MAC**.

> La nouvelle Device Key doit être copiée exactement depuis le boîtier, pas
> depuis l’ancien ni depuis une note. Si elle est erronée, le boîtier ne pourra
> pas récupérer les envois en attente. Pour corriger après coup, alignez
> `remote_playlists.device_key` et `device_servers.device_key` sur la clé
> réellement affichée par le boîtier, puis supprimez l’éventuel override du
> nouveau MAC.

## 8. Vérification de licence (Edge Function `quick-handler`)

L’application appelle la fonction Edge `quick-handler` avec la liste de ses
identifiants (MAC dérivée, MAC réelles, ANDROID_ID). Un même boîtier peut avoir
plusieurs lignes `licenses` : la MAC dérivée stable et une ou plusieurs MAC
réelles (Ethernet / Wi-Fi). La fonction ne doit donc jamais utiliser
`.single()` ni `.maybeSingle()` sur cette requête : elle doit récupérer toutes
les lignes correspondantes et en choisir une seule.

Le code source est versionné dans
`supabase/functions/quick-handler/index.ts`. Pour le déployer :
**Supabase → Edge Functions → `quick-handler` → Code → coller le fichier →
Deploy updates**.

Ordre de sélection :

1. la première identité envoyée par l’application (la MAC dérivée stable) ;
2. sinon, la licence valide avec la plus longue expiration ;
3. une licence sans date d’expiration est considérée illimitée.

Ainsi, un doublon de licence (MAC réelle + MAC dérivée) ne provoque plus de
`HTTP 500: JSON object requested, multiple (or no) rows returned`.

> Le panneau utilise uniquement la clé **publishable**. Les policies RLS
> n'autorisent que les comptes présents dans `public.admins`. Ne mettez jamais
> la clé `secret` / `service_role` dans ce fichier.
