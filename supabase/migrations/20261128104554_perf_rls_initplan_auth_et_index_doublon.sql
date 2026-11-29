alter policy bloque_anonymes_paiements on public.paiements
  using (coalesce((((select auth.jwt()) ->> 'is_anonymous'))::boolean, false) = false)
  with check (coalesce((((select auth.jwt()) ->> 'is_anonymous'))::boolean, false) = false);

alter policy bloque_anonymes_org_roles on public.org_roles
  using (coalesce((((select auth.jwt()) ->> 'is_anonymous'))::boolean, false) = false)
  with check (coalesce((((select auth.jwt()) ->> 'is_anonymous'))::boolean, false) = false);

alter policy demandes_select_non_anonyme on public.demandes
  using (coalesce((((select auth.jwt()) ->> 'is_anonymous'))::boolean, false) = false);

alter policy signalements_voir on public.signalements_citoyens
  using ((commune_id = (select org_commune())) or (citoyen_id = (select auth.uid())));

alter policy demandes_citoyen_voir on public.demandes_services
  using ((citoyen_id = (select auth.uid())) or (commune_id = (select org_commune())));

alter policy paiements_voir on public.paiements_taxes
  using ((citoyen_id = (select auth.uid())) or (commune_id = (select org_commune())));

drop index if exists public.paiements_taxes_reference_uq;