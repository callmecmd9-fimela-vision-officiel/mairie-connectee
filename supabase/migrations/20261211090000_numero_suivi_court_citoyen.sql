-- Numéro de suivi COURT (FIM-AAAA-NNNNNN) affiché au citoyen partout, comme pour les demandes de l'assistant WhatsApp.
-- Idempotente. Rejouable sans erreur.
--
-- Constat : une demande a DEUX identifiants.
--   * demandes.num_suivi : court (FIM-2026-000123), généré par le trigger demandes_set_num_suivi, déjà donné par l'assistant WhatsApp.
--   * demandes.numero    : long (XXX-0014-<32 caractères hexadécimaux>) ; c'est un SECRET porteur (« bearer ») : celui qui le détient
--                          peut suivre le dossier sans compte (suivre_demande / suivre_demandes). Il doit RESTER long et imprévisible.
-- Décision : on ne raccourcit pas `numero` (ce serait rendre les dossiers énumérables). On montre `num_suivi` au citoyen
-- (écran de dépôt, « Mes demandes », notifications, SMS) et on garde `numero` comme clé interne des RPC existantes (signatures inchangées).
-- Un numéro court seul ne donne JAMAIS accès à un dossier : il n'est résolu qu'en faveur du propriétaire connecté (citoyen_id = auth.uid()).

-- 1) Rétro-remplissage : les demandes antérieures à 20261128121700 n'ont pas de num_suivi. Ordre chronologique, sans toucher
--    aux autres déclencheurs (updated_at, historique, notifications) pour ne rien « re-notifier » ni changer la date de mise à jour.
do $$
declare r record;
begin
  if exists (select 1 from public.demandes where num_suivi is null) then
    alter table public.demandes disable trigger user;
    for r in select id, created_at from public.demandes where num_suivi is null order by created_at, id loop
      update public.demandes
         set num_suivi = 'FIM-' || to_char(r.created_at, 'YYYY') || '-' || lpad(nextval('public.demandes_num_suivi_seq')::text, 6, '0')
       where id = r.id;
    end loop;
    alter table public.demandes enable trigger user;
  end if;
end $$;

-- 2) Numéros courts d'une liste de dossiers : mêmes garde-fous que suivre_demandes (secret porteur valide OU propriétaire connecté).
create or replace function public.demande_num_court(p_commune text, p_numeros text[])
returns table(numero text, num_suivi text)
language sql stable security definer set search_path = '' as $f$
  select d.numero, d.num_suivi
    from public.demandes d
    join public.communes c on c.id = d.commune_id
   where c.slug = p_commune
     and d.numero in (select upper(trim(x)) from unnest(p_numeros[1:30]) as u(x))
     and (d.numero ~ '^[A-Z0-9]{3}-[0-9]{4}-[0-9A-F]{32}$'
          or ((select auth.uid()) is not null and d.citoyen_id = (select auth.uid())))
$f$;
revoke all on function public.demande_num_court(text, text[]) from public;
grant execute on function public.demande_num_court(text, text[]) to anon, authenticated;

-- 3) Le citoyen CONNECTÉ saisit son numéro court : on lui rend la clé interne de SON dossier (jamais celle d'un tiers,
--    réponse vide sinon : aucune énumération possible).
create or replace function public.demande_numero_par_suivi(p_commune text, p_num_suivi text)
returns text
language sql stable security definer set search_path = '' as $f$
  select d.numero
    from public.demandes d
    join public.communes c on c.id = d.commune_id
   where c.slug = p_commune
     and d.num_suivi = upper(btrim(coalesce(p_num_suivi, '')))
     and (select auth.uid()) is not null
     and d.citoyen_id = (select auth.uid())
   limit 1
$f$;
revoke all on function public.demande_numero_par_suivi(text, text) from public, anon;
grant execute on function public.demande_numero_par_suivi(text, text) to authenticated;

-- 4) Notification « Demande … » : le titre porte le numéro court (repli sur l'ancien si absent).
create or replace function public.trg_notif_demande()
returns trigger
language plpgsql
security definer
set search_path to ''
as $function$
begin
  if new.citoyen_id is not null
     and exists(select 1 from public.citoyens where user_id = new.citoyen_id) then
    insert into public.citoyen_notifications(user_id, commune_id, demande_id, titre, corps)
    values(
      new.citoyen_id, new.commune_id, new.id, 'Demande ' || coalesce(new.num_suivi, new.numero),
      case new.statut::text
        when 'orientee' then 'Votre demande a été transmise au service compétent.'
        when 'en_cours' then 'Votre demande est en cours de traitement.'
        when 'a_valider' then 'Votre demande est en cours de vérification.'
        when 'en_attente_pieces' then 'Des informations complémentaires sont nécessaires. Ouvrez votre dossier.'
        when 'acceptee' then 'Votre demande a été acceptée.'
        when 'pret_a_retirer' then 'Votre document est prêt. Ouvrez votre dossier pour savoir où et quand le retirer.'
        when 'traitee' then 'Votre demande a été traitée. Une réponse est disponible.'
        when 'redirigee' then 'Votre demande a été orientée vers l’organisme compétent.'
        when 'rejetee' then 'Votre demande a été rejetée. Consultez le motif.'
        when 'cloturee' then 'Votre dossier est clôturé.'
        else 'Le statut de votre demande a changé.'
      end
    );
  end if;
  return new;
end
$function$;

-- 5) Convocation « Présence requise ».
create or replace function private.notif_presence() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.presence_requise and new.citoyen_id is not null and (old.presence_requise is distinct from true or old.presence_pieces is distinct from new.presence_pieces) then
  begin
   insert into public.citoyen_notifications(user_id,commune_id,demande_id,titre,corps)
   values(new.citoyen_id,new.commune_id,new.id,'Présence requise – '||coalesce(new.num_suivi,new.numero),
     'Merci de vous présenter en mairie. À apporter : '||coalesce(nullif(new.presence_pieces,''),'selon les indications de la mairie'));
  exception when others then null; end;
 end if;
 return new;
end $$;

-- 6) SMS de changement de statut : numéro court dans le texte (160 caractères : le numéro long dépassait la limite d'un SMS).
create or replace function private.sms_sur_statut_demande() returns trigger language plpgsql security definer set search_path='' as $$
declare t text; b text; nom text;
begin
 if new.statut is not distinct from old.statut then return new; end if;
 begin
  t:=private.sms_normaliser(new.contact); if t is null then return new; end if;
  select c.nom into nom from public.communes c where c.id=new.commune_id; nom:=coalesce(nom,'Mairie');
  if new.statut='pret_a_retirer' then
   b:=nom||' : votre document (dossier '||coalesce(new.num_suivi,new.numero,'')||') est prêt. Retrait au guichet avec une pièce d’identité.';
   perform public.sms_enfiler(new.commune_id,t,'pret_a_retirer',b,case when length(b)>160 then 2 else 1 end);
  elsif new.statut in ('acceptee','rejetee','traitee','en_attente_pieces') then
   b:=nom||' : votre dossier '||coalesce(new.num_suivi,new.numero,'')||' est passé à « '||replace(new.statut,'_',' ')||' ».';
   perform public.sms_enfiler(new.commune_id,t,'statut_change',b,case when length(b)>160 then 2 else 1 end);
  end if;
 exception when others then null;   -- un SMS ne doit jamais empêcher le traitement d'une demande
 end;
 return new;
end $$;

-- Contrôle après application (SQL) :
--   select count(*) from public.demandes where num_suivi is null;                        -- attendu : 0
--   select proname, prosecdef, proconfig from pg_proc where proname in ('demande_num_court','demande_numero_par_suivi');
--   -- attendu : prosecdef = true, search_path vide ; demande_numero_par_suivi sans droit pour anon / public.
