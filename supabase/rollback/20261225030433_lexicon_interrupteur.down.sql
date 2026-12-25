-- Supprime l'interrupteur. Attention : le front masque alors le lexique pour tous.
delete from public.fonctionnalites_plateforme where code = 'lexicon';
