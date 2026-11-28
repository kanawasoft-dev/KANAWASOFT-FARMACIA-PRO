
revoke execute on function public.rls_auto_enable() from public, anon, authenticated;
create index if not exists pharmacies_created_by_idx on public.pharmacies(created_by);
