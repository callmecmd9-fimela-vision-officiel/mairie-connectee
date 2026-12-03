-- Remplace les 3 offres (essentiel / professionnel / premium) par 4 paliers selon la taille de la commune.
-- Appliquée en production le 2 décembre 2026. Les abonnements existants sont reclassés (essentiel -> petite, même prix 30 000) ;
-- ceux qui auraient été en professionnel / premium gardent leur ancien prix (prix_perso). Idempotent.
-- Retour arrière : réinsérer les 3 anciennes lignes de plans et remettre plan_code des abonnements concernés.
insert into public.plans(code,nom,prix_mensuel,actif,ordre) values
 ('petite','Petite commune',30000,true,1),
 ('moyenne','Commune moyenne',75000,true,2),
 ('grande','Grande commune',150000,true,3),
 ('ville','Ville (sur devis, à partir de)',300000,true,4)
on conflict (code) do update set nom=excluded.nom, prix_mensuel=excluded.prix_mensuel, actif=excluded.actif, ordre=excluded.ordre;
update public.abonnements a set prix_perso = coalesce(a.prix_perso,(select p.prix_mensuel from public.plans p where p.code=a.plan_code)) where a.plan_code in ('professionnel','premium');
update public.abonnements set plan_code='petite' where plan_code='essentiel';
update public.abonnements set plan_code='moyenne' where plan_code='professionnel';
update public.abonnements set plan_code='grande' where plan_code='premium';
delete from public.plans where code in ('essentiel','professionnel','premium');
