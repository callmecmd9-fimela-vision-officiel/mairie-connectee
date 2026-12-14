-- Durcissement du module « signalements de naissances et décès » (suite de 20261215100000).
-- 1) « Ajouter le relais » avec le numéro d'un relais DÉSACTIVÉ de la même commune le réactive avec un nouveau code
--    (au lieu d'une erreur « déjà enregistré »). Un relais ACTIF reste protégé : l'ajout échoue sans toucher à son code.
-- 2) Connexion mobile à temps de réponse constant : un calcul bcrypt par candidat, ou un calcul factice si le numéro
--    est inconnu. On ne peut plus déduire quels numéros sont enregistrés.
create or replace function public.sigec_relais(p_id uuid, p_nom text, p_fonction text, p_localite text, p_tel text, p_actif boolean)
returns text language plpgsql security definer set search_path = '' as $$
declare c uuid := private.my_commune(); code text; tel text := right(regexp_replace(coalesce(p_tel,''),'\D','','g'),9);
begin
  if c is null or coalesce(private.my_role()::text,'') not in ('maire','secretariat','etat_civil') then raise exception 'Droits insuffisants'; end if;
  if p_id is not null and p_actif is false then
    update public.relais_etat_civil set actif = false where id = p_id and commune_id = c;
    return null;
  end if;
  code := lpad(((('x'||encode(extensions.gen_random_bytes(4),'hex'))::bit(32)::bigint) % 100000000)::text, 8, '0');
  if p_id is null then
    update public.relais_etat_civil set nom = btrim(p_nom), fonction = p_fonction, localite = btrim(p_localite),
      code_hash = extensions.crypt(code, extensions.gen_salt('bf')), actif = true, echecs = 0, bloque_jusqu = null
    where commune_id = c and telephone = tel and not actif;
    if found then return code; end if;
    insert into public.relais_etat_civil(commune_id,nom,fonction,localite,telephone,code_hash)
    values (c, btrim(p_nom), p_fonction, btrim(p_localite), tel, extensions.crypt(code, extensions.gen_salt('bf')));
  else
    update public.relais_etat_civil set code_hash = extensions.crypt(code, extensions.gen_salt('bf')), actif = true, echecs = 0, bloque_jusqu = null
    where id = p_id and commune_id = c;
    if not found then raise exception 'Relais introuvable'; end if;
  end if;
  return code;
end $$;
revoke all on function public.sigec_relais(uuid,text,text,text,text,boolean) from public, anon;
grant execute on function public.sigec_relais(uuid,text,text,text,text,boolean) to authenticated;

create or replace function public.sigec_signaler(p_tel text, p_code text, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  r public.relais_etat_civil; x public.relais_etat_civil; d date; ok boolean := false; n int := 0;
  t text := right(regexp_replace(coalesce(p_tel,''),'\D','','g'),9);
  code text := coalesce(p_code,'');
  factice constant text := '$2a$06$04vlZNfAmz7yMlu5akNQJe5J0T03p0WAuAzk0QfKNSP3yZw.XG6aW';
  refus constant jsonb := jsonb_build_object('ok',false,'message','Accès refusé. Vérifiez vos identifiants ou réessayez dans 15 minutes.');
begin
  -- Un calcul bcrypt par relais actif portant ce numéro (évalué en premier, donc toujours exécuté).
  for x in select * from public.relais_etat_civil where telephone = t and actif order by created_at loop
    n := n + 1;
    if extensions.crypt(code, x.code_hash) = x.code_hash and not ok
       and coalesce(x.bloque_jusqu, '-infinity'::timestamptz) <= now()
       and coalesce((select c.statut::text from public.communes c where c.id = x.commune_id),'') not in ('suspendu','resilie') then
      r := x; ok := true;
    end if;
  end loop;
  if n = 0 then perform extensions.crypt(code, factice); end if;  -- numéro inconnu : même durée
  if not ok then
    update public.relais_etat_civil set echecs = case when echecs >= 4 then 0 else echecs + 1 end,
      bloque_jusqu = case when echecs >= 4 then now() + interval '15 minutes' end
     where telephone = t and actif and coalesce(bloque_jusqu, '-infinity'::timestamptz) <= now();
    return refus;
  end if;
  perform 1 from public.relais_etat_civil where id = r.id for update;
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
