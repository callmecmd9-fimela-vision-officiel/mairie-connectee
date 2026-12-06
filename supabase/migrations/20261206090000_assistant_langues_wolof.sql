-- Lot 13 : assistant en français et en wolof. Additif et idempotent.
-- Le wolof reste DÉSACTIVÉ (wolof_actif = false) tant qu'un locuteur n'a pas validé les textes : règle du projet.
-- Retour arrière : alter table ... drop column (colonnes ajoutées ci-dessous), puis re-grant des colonnes d'origine.
begin;
alter table public.assistant_conversations add column if not exists langue text not null default 'fr';
alter table public.assistant_conversations drop constraint if exists assistant_conversations_langue_check;
alter table public.assistant_conversations add constraint assistant_conversations_langue_check check (langue in ('fr', 'wo'));

alter table public.assistant_configs add column if not exists wolof_actif boolean not null default false;
alter table public.assistant_configs add column if not exists message_accueil_wo text;
alter table public.assistant_configs add column if not exists message_fallback_wo text;
alter table public.assistant_configs add column if not exists horaires_wo text;
alter table public.assistant_configs drop constraint if exists assistant_configs_wo_len;
alter table public.assistant_configs add constraint assistant_configs_wo_len check (
  (message_accueil_wo is null or char_length(message_accueil_wo) <= 1000)
  and (message_fallback_wo is null or char_length(message_fallback_wo) <= 1000)
  and (horaires_wo is null or char_length(horaires_wo) <= 1000));

alter table public.assistant_menu_items add column if not exists libelle_wo text;
alter table public.assistant_menu_items add column if not exists reponse_wo text;
alter table public.assistant_menu_items drop constraint if exists assistant_menu_items_wo_len;
alter table public.assistant_menu_items add constraint assistant_menu_items_wo_len check (
  (libelle_wo is null or char_length(libelle_wo) <= 24) and (reponse_wo is null or char_length(reponse_wo) <= 1000));

-- Droits de colonnes (même schéma que les lots précédents) : les gestionnaires lisent et modifient les textes wolof ;
-- ils ne peuvent pas modifier l'état de la conversation. La RLS existante (commune + rôle) continue de s'appliquer.
grant select (wolof_actif, message_accueil_wo, message_fallback_wo, horaires_wo) on public.assistant_configs to authenticated;
grant update (wolof_actif, message_accueil_wo, message_fallback_wo, horaires_wo) on public.assistant_configs to authenticated;
grant update (libelle_wo, reponse_wo) on public.assistant_menu_items to authenticated;
commit;
