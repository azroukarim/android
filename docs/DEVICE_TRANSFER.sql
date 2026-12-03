-- Streamplayer — transfert d'un boîtier vers un nouveau MAC
-- À exécuter une seule fois dans Supabase → SQL Editor.
-- Prérequis : docs/REMOTE_PLAYLISTS.sql (tables + fonctions du portail) et
-- public.is_admin() (voir docs/README.md).
--
-- Ce script ajoute uniquement une fonction. Il ne déplace aucune donnée tant
-- que l'administrateur ne lance pas le transfert depuis index.html.

begin;

create or replace function public.device_portal_transfer(
  p_old_fingerprint text,
  p_new_fingerprint text,
  p_new_key text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_old_fp text := upper(trim(coalesce(p_old_fingerprint, '')));
  v_new_fp text := upper(trim(coalesce(p_new_fingerprint, '')));
  v_new_key text := trim(coalesce(p_new_key, ''));
  v_old_key text;
  v_old_id uuid;
  v_old_active boolean;
  v_old_expires timestamptz;
  v_old_activated timestamptz;
  v_old_notes text;
  v_old_license_key text;
  v_new_id uuid;
  v_new_active boolean;
  v_new_expires timestamptz;
  v_new_activated timestamptz;
  v_new_notes text;
  v_new_license_key text;
  v_license text := 'missing';
  v_playlists integer := 0;
  v_servers integer := 0;
  v_commands integer := 0;
begin
  if not public.is_admin() then
    raise exception 'access denied';
  end if;
  if v_old_fp = '' or v_new_fp = '' then
    raise exception 'missing fingerprint';
  end if;
  if v_old_fp = v_new_fp then
    raise exception 'same fingerprint';
  end if;
  if v_new_key !~ '^[0-9]{6}$' then
    raise exception 'invalid device key';
  end if;

  -- Refuse un ancien identifiant totalement inconnu : cela évite de créer
  -- une Device Key orpheline à cause d'une faute de frappe.
  if not exists (
    select 1 from public.licenses l
    where lower(l.device_fingerprint) = lower(v_old_fp)
  ) and not exists (
    select 1 from public.remote_playlists r
    where lower(r.device_fingerprint) = lower(v_old_fp)
  ) and not exists (
    select 1 from public.device_servers s
    where lower(s.device_fingerprint) = lower(v_old_fp)
  ) and not exists (
    select 1 from public.device_key_overrides o
    where lower(o.device_fingerprint) = lower(v_old_fp)
  ) and not exists (
    select 1 from public.remote_commands c
    where lower(c.device_fingerprint) = lower(v_old_fp)
  ) then
    raise exception 'old device not found';
  end if;

  -- Clé de l'ancien boîtier : override prioritaire, puis serveurs remontés,
  -- puis envois du panneau. Elle sert de previous_key pour le portail.
  select o.device_key into v_old_key
  from public.device_key_overrides o
  where lower(o.device_fingerprint) = lower(v_old_fp);
  if v_old_key is null then
    select r.device_key into v_old_key
    from public.remote_playlists r
    where lower(r.device_fingerprint) = lower(v_old_fp)
    order by r.created_at desc
    limit 1;
  end if;
  if v_old_key is null then
    select s.device_key into v_old_key
    from public.device_servers s
    where lower(s.device_fingerprint) = lower(v_old_fp)
    order by s.updated_at desc
    limit 1;
  end if;
  v_old_key := coalesce(trim(v_old_key), '');

  -- Licence : on déplace l'ancienne, ou on fusionne avec celle déjà présente
  -- sous le nouveau MAC. Si l'ancienne a déjà été renommée à la main vers le
  -- nouveau MAC, on ne fait rien et on le signale.
  select l.id, l.is_active, l.expires_at, l.activated_at, l.notes, l.license_key
  into v_old_id, v_old_active, v_old_expires, v_old_activated, v_old_notes, v_old_license_key
  from public.licenses l
  where lower(l.device_fingerprint) = lower(v_old_fp)
  limit 1;

  select l.id, l.is_active, l.expires_at, l.activated_at, l.notes, l.license_key
  into v_new_id, v_new_active, v_new_expires, v_new_activated, v_new_notes, v_new_license_key
  from public.licenses l
  where lower(l.device_fingerprint) = lower(v_new_fp)
  limit 1;

  if v_old_id is not null and v_new_id is null then
    update public.licenses
    set device_fingerprint = v_new_fp
    where id = v_old_id;
    v_license := 'moved';
  elsif v_old_id is not null and v_new_id is not null then
    -- Une licence sans expiration est illimitée : elle gagne sur une date.
    update public.licenses
    set is_active = coalesce(v_old_active, false) or coalesce(v_new_active, false),
        expires_at = case
          when v_old_expires is null or v_new_expires is null then null
          else greatest(v_old_expires, v_new_expires)
        end,
        activated_at = least(v_old_activated, v_new_activated),
        notes = nullif(concat_ws(' | ',
          nullif(v_new_notes, ''),
          nullif(v_old_notes, '')
        ), ''),
        license_key = coalesce(nullif(v_new_license_key, ''), v_old_license_key)
    where id = v_new_id;
    delete from public.licenses where id = v_old_id;
    v_license := 'merged';
  elsif v_new_id is not null then
    v_license := 'already_new';
  end if;

  -- La clé affichée par le nouveau boîtier devient la clé courante du nouveau
  -- MAC. L'ancienne clé reste acceptée comme previous_key pour le portail.
  insert into public.device_key_overrides
    (device_fingerprint, device_key, previous_key, created_at, updated_at)
  values
    (v_new_fp, v_new_key, v_old_key, now(), now())
  on conflict (device_fingerprint) do update
    set device_key = excluded.device_key,
        previous_key = excluded.previous_key,
        updated_at = now();

  delete from public.device_key_overrides o
  where lower(o.device_fingerprint) = lower(v_old_fp)
    and o.device_fingerprint <> v_new_fp;

  -- Les serveurs configurés localement sur l'ancien boîtier ne vivent que
  -- dans device_servers (miroir). On les transforme en envois en attente pour
  -- que le nouveau boîtier les réimporte. Sans cette étape, le premier
  -- report() du boîtier réinitialiserait device_servers à vide.
  insert into public.remote_playlists
    (device_fingerprint, device_key, type, name, url, username, password, mac,
     is_active, delivered_at)
  select distinct on (lower(s.type), s.url, s.username, s.password, s.mac)
    v_new_fp,
    v_new_key,
    lower(s.type),
    s.name,
    s.url,
    s.username,
    s.password,
    s.mac,
    true,
    null
  from public.device_servers s
  where lower(s.device_fingerprint) = lower(v_old_fp)
    and not exists (
      select 1
      from public.remote_playlists r
      where lower(r.device_fingerprint) = lower(v_new_fp)
        and lower(r.type) = lower(s.type)
        and r.url = s.url
        and r.username = s.username
        and r.password = s.password
        and r.mac = s.mac
    )
  order by
    lower(s.type), s.url, s.username, s.password, s.mac, s.updated_at desc;
  get diagnostics v_servers = row_count;

  -- Envois déjà présents sous l'ancien MAC : on supprime les doublons
  -- éventuels déjà créés sous le nouveau, puis on déplace et on remet en
  -- attente pour que le nouveau boîtier les récupère.
  delete from public.remote_playlists n
  using public.remote_playlists o
  where lower(n.device_fingerprint) = lower(v_new_fp)
    and lower(o.device_fingerprint) = lower(v_old_fp)
    and lower(n.type) = lower(o.type)
    and n.url = o.url
    and n.username = o.username
    and n.password = o.password
    and n.mac = o.mac;

  update public.remote_playlists r
  set device_fingerprint = v_new_fp,
      device_key = v_new_key,
      delivered_at = null,
      is_active = true
  where lower(r.device_fingerprint) = lower(v_old_fp);
  get diagnostics v_playlists = row_count;

  -- Les commandes en attente visaient les local_id de l'ancienne installation.
  -- Après réinstallation elles ne peuvent plus s'appliquer : on les annule.
  delete from public.remote_commands c
  where lower(c.device_fingerprint) = lower(v_old_fp);
  get diagnostics v_commands = row_count;

  return jsonb_build_object(
    'old_fingerprint', v_old_fp,
    'new_fingerprint', v_new_fp,
    'license', v_license,
    'playlists', v_playlists,
    'servers', v_servers,
    'commands_cancelled', v_commands
  );
end;
$$;

revoke all on function public.device_portal_transfer(text, text, text) from public;
grant execute on function public.device_portal_transfer(text, text, text) to authenticated;

-- Un transfert peut remonter plus de 10 serveurs. On augmente la limite pour
-- que le boîtier les récupère en une seule passe (au lieu de plusieurs
-- redémarrages). Le reste de la fonction est identique à REMOTE_PLAYLISTS.sql.
create or replace function public.pull_remote_playlists(
  p_fingerprint text,
  p_key text
)
returns setof public.remote_playlists
language sql
security definer
set search_path = public
as $$
  select *
  from public.remote_playlists
  where lower(device_fingerprint) = lower(trim(p_fingerprint))
    and device_key = trim(p_key)
    and is_active
    and delivered_at is null
  order by created_at
  limit 100;
$$;

revoke all on function public.pull_remote_playlists(text, text) from public;
grant execute on function public.pull_remote_playlists(text, text) to anon, authenticated;

-- Force PostgREST to refresh its schema cache immediately.
notify pgrst, 'reload schema';

commit;
