
-- KANAWA SOFT FARMACIA PRO: endurecimento do fluxo de adesao
-- Funcoes SECURITY INVOKER: RLS continua a ser aplicada ao utilizador autenticado.

drop policy if exists pharmacies_update_admin on public.pharmacies;
create policy pharmacies_update_admin on public.pharmacies
for update to authenticated
using (private.is_platform_admin())
with check (private.is_platform_admin());

drop policy if exists members_insert_owner_or_self_owner on public.pharmacy_members;
create policy members_insert_owner_or_self_owner on public.pharmacy_members
for insert to authenticated
with check (
  (
    user_id = (select auth.uid())
    and role = 'pharmacy_owner'
    and status = 'pending'
    and exists (
      select 1 from public.pharmacies p
      where p.id = pharmacy_members.pharmacy_id
        and p.created_by = (select auth.uid())
        and p.status = 'pending'
    )
  )
  or private.has_pharmacy_role(pharmacy_id, array['pharmacy_owner','pharmacy_admin'])
  or private.is_platform_admin()
);

create or replace function private.guard_pharmacy_onboarding()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
begin
  if not private.is_platform_admin() then
    if tg_op = 'INSERT' then
      new.status := 'pending';
    elsif new.status is distinct from old.status then
      raise exception 'Só a Central KANAWA SOFT pode alterar o estado da farmácia.';
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists trg_guard_pharmacy_onboarding on public.pharmacies;
create trigger trg_guard_pharmacy_onboarding
before insert or update on public.pharmacies
for each row execute function private.guard_pharmacy_onboarding();

create or replace function private.guard_pharmacy_member_activation()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
begin
  if not private.is_platform_admin() then
    if tg_op = 'UPDATE' and (
      new.status is distinct from old.status
      or new.role is distinct from old.role
      or new.user_id is distinct from old.user_id
      or new.pharmacy_id is distinct from old.pharmacy_id
    ) then
      if old.user_id = (select auth.uid())
         or (old.status <> 'active' and new.status = 'active')
         or new.role = 'pharmacy_owner' and old.role <> 'pharmacy_owner' then
        raise exception 'A Central KANAWA SOFT controla a activação e a função de proprietário.';
      end if;
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists trg_guard_pharmacy_member_activation on public.pharmacy_members;
create trigger trg_guard_pharmacy_member_activation
before update on public.pharmacy_members
for each row execute function private.guard_pharmacy_member_activation();

create or replace function private.guard_application_submission()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
declare
  missing_count integer;
begin
  if new.status = 'submitted' and old.status is distinct from 'submitted'
     and not private.is_platform_admin() then
    select count(*) into missing_count
    from unnest(array[
      'Certidão comercial',
      'Cartão de contribuinte / NIF',
      'Alvará ou licença',
      'BI do representante',
      'Documento do director técnico'
    ]) required(document_type)
    where not exists (
      select 1 from public.pharmacy_documents d
      where d.pharmacy_id = new.pharmacy_id
        and d.document_type = required.document_type
        and d.status <> 'rejected'
    );
    if missing_count > 0 then
      raise exception 'Faltam documentos obrigatórios ou existem documentos rejeitados (%).', missing_count;
    end if;
    new.submitted_at := coalesce(new.submitted_at, now());
  end if;
  return new;
end;
$$;

drop trigger if exists trg_guard_application_submission on public.pharmacy_applications;
create trigger trg_guard_application_submission
before update on public.pharmacy_applications
for each row execute function private.guard_application_submission();

create or replace function public.submit_pharmacy_application(p_pharmacy_id uuid)
returns jsonb
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_application public.pharmacy_applications%rowtype;
  v_missing text[];
begin
  if not private.has_pharmacy_role(p_pharmacy_id, array['pharmacy_owner']) then
    raise exception 'Sem permissão para submeter esta candidatura.';
  end if;

  select array_agg(req.document_type)
    into v_missing
  from unnest(array[
    'Certidão comercial',
    'Cartão de contribuinte / NIF',
    'Alvará ou licença',
    'BI do representante',
    'Documento do director técnico'
  ]) req(document_type)
  where not exists (
    select 1 from public.pharmacy_documents d
    where d.pharmacy_id = p_pharmacy_id
      and d.document_type = req.document_type
      and d.status <> 'rejected'
  );

  if coalesce(array_length(v_missing,1),0) > 0 then
    raise exception 'Documentos em falta: %', array_to_string(v_missing, '; ');
  end if;

  update public.pharmacy_applications
     set status = 'submitted', submitted_at = now()
   where pharmacy_id = p_pharmacy_id
     and status in ('draft','documents_pending','rejected')
   returning * into v_application;

  if not found then
    raise exception 'A candidatura não existe ou não pode ser submetida neste estado.';
  end if;

  return jsonb_build_object('success', true, 'status', v_application.status,
                            'submitted_at', v_application.submitted_at);
end;
$$;

create or replace function public.review_pharmacy_application(
  p_pharmacy_id uuid,
  p_decision text,
  p_reason text default null
)
returns jsonb
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_application public.pharmacy_applications%rowtype;
  v_missing text[];
  v_pending_count integer;
begin
  if not private.is_platform_admin() then
    raise exception 'Apenas a Central KANAWA SOFT pode rever candidaturas.';
  end if;
  if p_decision not in ('approved','rejected','in_review') then
    raise exception 'Decisão inválida.';
  end if;
  if p_decision = 'rejected' and nullif(trim(p_reason),'') is null then
    raise exception 'O motivo da rejeição é obrigatório.';
  end if;

  select * into v_application
  from public.pharmacy_applications
  where pharmacy_id = p_pharmacy_id
  for update;

  if not found then raise exception 'Candidatura não encontrada.'; end if;

  if p_decision = 'approved' then
    if v_application.status <> 'submitted' then
      raise exception 'A candidatura deve estar submetida antes da aprovação.';
    end if;

    select array_agg(req.document_type) into v_missing
    from unnest(array[
      'Certidão comercial',
      'Cartão de contribuinte / NIF',
      'Alvará ou licença',
      'BI do representante',
      'Documento do director técnico'
    ]) req(document_type)
    where not exists (
      select 1 from public.pharmacy_documents d
      where d.pharmacy_id = p_pharmacy_id
        and d.document_type = req.document_type
        and d.status = 'approved'
    );
    if coalesce(array_length(v_missing,1),0) > 0 then
      raise exception 'Documentos por aprovar ou em falta: %', array_to_string(v_missing, '; ');
    end if;

    select count(*) into v_pending_count
    from public.pharmacy_documents d
    where d.pharmacy_id = p_pharmacy_id and d.status <> 'approved';
    if v_pending_count > 0 then
      raise exception 'Existem documentos que ainda não foram aprovados.';
    end if;
  end if;

  update public.pharmacy_applications
     set status = p_decision,
         reviewed_by = (select auth.uid()),
         reviewed_at = now(),
         rejection_reason = case when p_decision='rejected' then trim(p_reason) else null end
   where pharmacy_id = p_pharmacy_id;

  if p_decision = 'approved' then
    update public.pharmacies set status = 'active' where id = p_pharmacy_id;
    update public.pharmacy_members set status = 'active'
      where pharmacy_id = p_pharmacy_id and role = 'pharmacy_owner';
  elsif p_decision = 'rejected' then
    update public.pharmacies set status = 'pending' where id = p_pharmacy_id;
    update public.pharmacy_members set status = 'pending'
      where pharmacy_id = p_pharmacy_id and role = 'pharmacy_owner';
  end if;

  return jsonb_build_object('success',true,'status',p_decision,'pharmacy_id',p_pharmacy_id);
end;
$$;

revoke all on function public.submit_pharmacy_application(uuid) from public, anon;
grant execute on function public.submit_pharmacy_application(uuid) to authenticated;
revoke all on function public.review_pharmacy_application(uuid,text,text) from public, anon;
grant execute on function public.review_pharmacy_application(uuid,text,text) to authenticated;

