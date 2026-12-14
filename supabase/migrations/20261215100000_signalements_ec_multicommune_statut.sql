-- Correctifs du module « signalements de naissances et décès » (suite de 20261215090000).
-- 1) Un même numéro peut être relais dans plusieurs communes : unicité par (commune, téléphone) et non plus globale.
--    La connexion mobile retrouve le relais par numéro ET code (aucune fuite « numéro déjà utilisé ailleurs »).
-- 2) Une commune suspendue ou résiliée ne reçoit plus de signalements (cohérent avec private.hors_maintenance).
alter table public.relais_etat_civil drop constraint if exists relais_etat_civil_telephone_key;
create unique index if not exists relais_ec_commune_tel_uniq on public.relais_etat_civil(commune_id, telephone);

create or replace function public.sigec_signaler(p_tel text, p_code text, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  r public.relais_etat_civil; d date;
  t text := right(regexp_replace(coalesce(p_tel,''),'\D','','g'),9);
  refus constant jsonb := jsonb_build_object('ok',false,'message','Accès refusé. Vérifiez vos identifiants ou réessayez dans 15 minutes.');
begin
  -- Relais actif, non bloqué, d'une commune en service, dont le code correspond.
  select x.* into r from public.relais_etat_civil x
    join public.communes c on c.id = x.commune_id
   where x.telephone = t and x.actif
     and coalesce(c.statut::text,'') not in ('suspendu','resilie')
     and coalesce(x.bloque_jusqu, '-infinity'::timestamptz) <= now()
     and extensions.crypt(coalesce(p_code,''), x.code_hash) = x.code_hash
   order by x.created_at
   limit 1
   for update of x;
  if not found then
    -- Échec : on compte la tentative sur les relais actifs non bloqués de ce numéro (5 échecs = 15 min).
    update public.relais_etat_civil set echecs = case when echecs >= 4 then 0 else echecs + 1 end,
      bloque_jusqu = case when echecs >= 4 then now() + interval '15 minutes' end
     where telephone = t and actif and coalesce(bloque_jusqu, '-infinity'::timestamptz) <= now();
    return refus;
  end if;
  update public.relais_etat_civil set echecs = 0 where id = r.id;
  if (select count(*) from public.signalements_ec where relais_id = r.id and created_at > now() - interval '1 day') >= 30 then
    return jsonb_build_object('ok',false,'message','Limite quotidienne atteinte.');
  end if;
  begin
    d := (p->>'date_fait')::date;
    if d is null or d > current_date or d < current_date - 366 then raise exception 'date'; end if;
    insert into public.signalements_ec(id,commune_id,relais_id,type,date_fait,lieu,personne,sexe,contact_nom,contact_tel)
    values ((p->>'id')::uuid, r.commune_id, r.id, p->>'type', d, btrim(p->>'lieu'), nullif(btrim(p->>'personne'),''),
      nullif(p->>'sexe',''), btrim(p->>'contact_nom'), nullif(btrim(p->>'contact_tel'),''))
    on conflict (id) do nothing;
  exception when others then
    return jsonb_build_object('ok',false,'message','Informations incomplètes ou invalides.');
  end;
  return jsonb_build_object('ok',true);
end $$;
revoke all on function public.sigec_signaler(text,text,jsonb) from public, anon;
grant execute on function public.sigec_signaler(text,text,jsonb) to anon, authenticated;
