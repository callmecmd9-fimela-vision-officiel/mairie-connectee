-- Interrupteur Super Admin du lexique (MAIRIE LEXICON). Masqué par défaut. Idempotent.
insert into public.fonctionnalites_plateforme (code, libelle, suspendue, motif)
values ('lexicon', 'MAIRIE LEXICON (menus du lexique)', true,
        'Masqué par défaut. Activé : les menus du lexique apparaissent pour les comptes ayant un rôle lexique.')
on conflict (code) do nothing;
