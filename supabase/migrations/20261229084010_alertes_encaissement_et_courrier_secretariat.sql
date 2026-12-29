-- APPLIQUÉE en production le 29/12/2026. Les finances sont alertées des demandes à encaisser ; le secrétariat d'un courrier qui lui est réaffecté.
create function private.alerte_encaissement() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.statut_paiement::text <> 'non_paye' or coalesce(nullif(new.montant_du, 0), new.montant, 0) <= 0 then return null; end if;
  if tg_op = 'UPDATE' then
    if old.statut_paiement is not distinct from new.statut_paiement
       and not (new.statut::text = 'a_payer' and old.statut is distinct from new.statut) then return null; end if;
  end if;
  begin
    insert into public.notifications(commune_id, user_id, titre, corps, lien)
    select new.commune_id, p.id, 'Demande à encaisser', coalesce(new.num_suivi, new.numero, ''), 'demande:' || new.id
    from public.profiles p
    where p.commune_id = new.commune_id and coalesce(p.actif, true) and p.role = 'finances'
      and p.id is distinct from (select auth.uid());
  exception when others then null;
  end;
  return null;
end $$;
revoke all on function private.alerte_encaissement() from public, anon, authenticated;
create trigger alerte_encaissement after insert or update on public.demandes
for each row execute function private.alerte_encaissement();

create function private.alerte_courrier_secretariat() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.sens = 'in' and new.service = 'secretariat' and old.service is distinct from new.service then
    begin
      perform private.notifier_role(new.commune_id, 'secretariat', 'Courrier affecté', new.reference || ' : ' || new.objet, 's_cin');
    exception when others then null;
    end;
  end if;
  return null;
end $$;
revoke all on function private.alerte_courrier_secretariat() from public, anon, authenticated;
create trigger alerte_courrier_secretariat after update on public.courrier
for each row execute function private.alerte_courrier_secretariat();
