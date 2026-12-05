-- Test de la rotation d'empreinte (migration assistant_hash_versionne). À jouer sur une base de développement.
-- Tout est annulé à la fin ; une anomalie lève une erreur qui nomme le contrôle en échec.
begin;
do $t$
declare
  c uuid; ho text := repeat('a',64); hn text := repeat('b',64); hc text := repeat('c',64); hd text := repeat('d',64);
  v_date timestamptz; ok boolean; n int; res jsonb;
begin
  select id into c from public.communes limit 1;
  if c is null then raise exception 'Il faut au moins une commune dans la base de test'; end if;

  perform public.assistant_opt_in(c, ho, 'v1:AAAA', 1::smallint);
  perform public.assistant_handoff_open(c, ho, 'v1:BBBB', 1::smallint);
  insert into public.assistant_conversations (commune_id, contact_hash) values (c, ho);
  select consenti_le into v_date from public.assistant_contacts where commune_id = c and contact_hash = ho;

  if public.assistant_rekey_contact(c, ho, hn, 2::smallint, 'v1:CCCC') <> 'migre' then raise exception 'échec : migration'; end if;
  if not (select count(*) = 1 and bool_and(hash_version = 2 and msisdn_chiffre = 'v1:CCCC' and consenti_le = v_date)
            from public.assistant_contacts where commune_id = c and contact_hash = hn) then raise exception 'échec : contact (version, numéro rechiffré, date du consentement conservée)'; end if;
  if exists (select 1 from public.assistant_contacts where commune_id = c and contact_hash = ho) then raise exception 'échec : ancienne empreinte encore présente'; end if;
  if not (select count(*) = 1 and bool_and(hash_version = 2 and msisdn_chiffre = 'v1:CCCC') from public.assistant_handoffs where commune_id = c and contact_hash = hn) then raise exception 'échec : demande d''agent'; end if;
  if not exists (select 1 from public.assistant_conversations where commune_id = c and contact_hash = hn) then raise exception 'échec : conversation'; end if;
  if public.assistant_rekey_contact(c, ho, hn, 2::smallint, 'v1:CCCC') <> 'aucun' then raise exception 'échec : rejeu non neutre'; end if;
  if public.assistant_rekey_contact(c, hn, hn, 2::smallint, 'v1:CCCC') <> 'aucun' then raise exception 'échec : même empreinte'; end if;

  perform public.assistant_opt_out(c, hn);
  if not (select consentement = 'retire' and msisdn_chiffre is null from public.assistant_contacts where commune_id = c and contact_hash = hn)
     or exists (select 1 from public.assistant_handoffs where commune_id = c and contact_hash = hn) then raise exception 'échec : STOP après rotation'; end if;

  perform public.assistant_opt_in(c, hc, 'v1:DDDD', 1::smallint);
  ok := false;
  begin perform public.assistant_rekey_contact(c, hc, hd, 2::smallint, null); exception when others then ok := true; end;
  if not ok then raise exception 'échec : un consentement actif ne doit pas migrer sans numéro'; end if;
  ok := false; begin perform public.assistant_rekey_contact(c, 'xyz', hn, 2::smallint, 'v1:E'); exception when others then ok := true; end;
  if not ok then raise exception 'échec : empreinte invalide acceptée'; end if;
  ok := false; begin perform public.assistant_rekey_contact(c, hc, hn, 12::smallint, 'v1:E'); exception when others then ok := true; end;
  if not ok then raise exception 'échec : version hors 1..9 acceptée'; end if;

  select count(*) into n from public.assistant_hash_versions() where version = 1 and contacts >= 1;
  if n <> 1 then raise exception 'échec : assistant_hash_versions'; end if;
  ok := false; begin perform public.assistant_hash_retirer(2::smallint, 2::smallint); exception when others then ok := true; end;
  if not ok then raise exception 'échec : retrait de la version courante accepté'; end if;
  res := public.assistant_hash_retirer(1::smallint, 2::smallint);  -- appel séparé : une sous-requête de la même expression ne verrait pas la suppression
  if (res->>'contacts_supprimes')::int < 1 or exists (select 1 from public.assistant_contacts where commune_id = c and contact_hash = hc) then raise exception 'échec : retrait de la version 1'; end if;

  if not (select bool_and(has_function_privilege('service_role', f, 'execute') and not has_function_privilege('anon', f, 'execute') and not has_function_privilege('authenticated', f, 'execute'))
            from unnest(array['public.assistant_opt_in(uuid,text,text,smallint)', 'public.assistant_handoff_open(uuid,text,text,smallint)',
                              'public.assistant_rekey_contact(uuid,text,text,smallint,text)', 'public.assistant_hash_versions()',
                              'public.assistant_hash_retirer(smallint,smallint)']) f) then raise exception 'échec : droits d''exécution'; end if;
  raise notice 'assistant_hash.sql : tous les contrôles passent';
end $t$;
rollback;
