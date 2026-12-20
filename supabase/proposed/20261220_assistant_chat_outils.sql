-- PROPOSÉE — à appliquer par le propriétaire après relecture (ne pas lancer depuis une session d'assistant).
-- Assistant de chat « agent » (supabase/functions/assistant-chat/agent.mjs) : modification, par le citoyen, du TEXTE de sa demande.
-- Tout le reste (suivi, création de demande, rendez-vous) réutilise des fonctions DÉJÀ en production :
--   suivi_public, assistant_demande_creer, assistant_rdv_dates / _heures / _creer / _liste / _annuler.
-- Preuve d'identité : numéro de suivi ET téléphone du dépôt (telephone, ou contact s'il ressemble à un numéro), comme suivi_public.
-- Portée volontairement étroite : seule la colonne `message`, seulement tant que statut = 'nouvelle' (pas encore prise en charge).
-- Aucune colonne protégée n'est touchée (trg_demande_fin_garde ne s'applique donc pas). Réservée à service_role.
-- À TESTER d'abord sur une branche / un environnement de préproduction : le trigger assistant_trigger_demandes peut réagir aux UPDATE.
-- Retour arrière : drop function public.assistant_demande_modifier(uuid, text, text, text);
begin;
create or replace function public.assistant_demande_modifier(p_commune uuid, p_num text, p_tel text, p_message text)
returns boolean
language plpgsql security definer set search_path = '' as $$
declare
  n text := upper(btrim(coalesce(p_num, '')));
  tel text := right(regexp_replace(coalesce(p_tel, ''), '\D', '', 'g'), 9);
  msg text := btrim(coalesce(p_message, ''));
  d record;
begin
  if n !~ '^FIM-[0-9]{4}-[0-9]{6}$' or char_length(regexp_replace(coalesce(p_tel, ''), '\D', '', 'g')) < 9 then return false; end if;
  if char_length(msg) < 5 or char_length(msg) > 500 then raise exception 'message'; end if;
  perform private.limiter('assistant-mod:num:' || n, 10, interval '1 hour');
  select x.id, x.commune_id, x.num_suivi into d
    from public.demandes x
   where x.commune_id = p_commune and x.num_suivi = n and x.statut = 'nouvelle'
     and (
       right(regexp_replace(coalesce(x.telephone, ''), '\D', '', 'g'), 9) = tel
       or (x.contact ~ '^[+()0-9 .-]{9,40}$' and right(regexp_replace(x.contact, '\D', '', 'g'), 9) = tel)
     )
   for update of x;
  if d.id is null then
    perform pg_sleep(0.5);
    return false;
  end if;
  update public.demandes set message = msg where id = d.id;
  begin
    insert into public.notifications (user_id, commune_id, titre, corps)
    select p.id, d.commune_id, 'Demande modifiée ' || d.num_suivi, 'Le citoyen a corrigé le texte de sa demande ' || d.num_suivi || ' via l''assistant.'
      from public.profiles p where p.commune_id = d.commune_id and p.role in ('maire', 'cabinet', 'secretariat');
  exception when others then null;
  end;
  return true;
end $$;

revoke all on function public.assistant_demande_modifier(uuid, text, text, text) from public, anon, authenticated;
grant execute on function public.assistant_demande_modifier(uuid, text, text, text) to service_role;
commit;
