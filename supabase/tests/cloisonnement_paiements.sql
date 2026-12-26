-- Politique antérieure à 20261128104554 (relevée en production le 2026-12-26). Base JETABLE uniquement.
create policy paiements_voir on public.paiements_taxes for select to authenticated
  using (citoyen_id = (select auth.uid()) or commune_id = (select public.org_commune()));
