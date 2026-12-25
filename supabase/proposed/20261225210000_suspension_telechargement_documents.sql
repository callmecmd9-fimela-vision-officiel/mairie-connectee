-- PROPOSITION, NON APPLIQUÉE.
-- Quand « delivrance_en_ligne » est suspendue, le citoyen ne peut plus télécharger les documents déjà joints.
-- Aucun fichier supprimé ; le personnel de la commune garde l’accès ; l’accès revient si la suspension est levée.
-- Retour arrière : rejouer ce ALTER POLICY sans la ligne « fonctionnalite_active ».
begin;
alter policy docdel_cit_sel on storage.objects using (
  bucket_id = 'documents-delivres'
  and public.fonctionnalite_active('delivrance_en_ligne')
  and exists (select 1 from public.demandes d where d.document_url = objects.name and d.citoyen_id = (select auth.uid()))
);
commit;
