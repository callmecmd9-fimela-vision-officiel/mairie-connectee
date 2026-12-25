-- Interrupteur Super Admin de l'assistant vocal du portail citoyen. Suspendu par défaut (voix désactivée). Idempotent.
insert into public.fonctionnalites_plateforme (code, libelle, suspendue, motif)
values ('assistant_voix', 'Assistant vocal du portail citoyen', true,
        'Désactivé par défaut. Activé : le bouton « Parler » apparaît dans l’assistant du portail citoyen (écoute, lecture à voix haute, démarrer ou suivre une demande à la voix).')
on conflict (code) do nothing;

create or replace function public.assistant_voix_active() returns boolean
language sql stable security definer set search_path = '' as
$$ select not coalesce((select suspendue from public.fonctionnalites_plateforme where code = 'assistant_voix'), true) $$;

revoke all on function public.assistant_voix_active() from public;
grant execute on function public.assistant_voix_active() to anon, authenticated, service_role;
