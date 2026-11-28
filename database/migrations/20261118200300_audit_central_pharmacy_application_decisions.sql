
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
  select * into v_application from public.pharmacy_applications
  where pharmacy_id=p_pharmacy_id for update;
  if not found then raise exception 'Candidatura não encontrada.'; end if;

  if p_decision='approved' then
    if v_application.status <> 'submitted' then
      raise exception 'A candidatura deve estar submetida antes da aprovação.';
    end if;
    select array_agg(req.document_type) into v_missing
    from unnest(array[
      'Certidão comercial','Cartão de contribuinte / NIF','Alvará ou licença',
      'BI do representante','Documento do director técnico'
    ]) req(document_type)
    where not exists (
      select 1 from public.pharmacy_documents d
      where d.pharmacy_id=p_pharmacy_id and d.document_type=req.document_type
        and d.status='approved'
    );
    if coalesce(array_length(v_missing,1),0)>0 then
      raise exception 'Documentos por aprovar ou em falta: %',array_to_string(v_missing,'; ');
    end if;
    select count(*) into v_pending_count from public.pharmacy_documents d
    where d.pharmacy_id=p_pharmacy_id and d.status <> 'approved';
    if v_pending_count>0 then raise exception 'Existem documentos que ainda não foram aprovados.'; end if;
  end if;

  update public.pharmacy_applications
    set status=p_decision,reviewed_by=(select auth.uid()),reviewed_at=now(),
        rejection_reason=case when p_decision='rejected' then trim(p_reason) else null end
    where pharmacy_id=p_pharmacy_id;

  if p_decision='approved' then
    update public.pharmacies set status='active' where id=p_pharmacy_id;
    update public.pharmacy_members set status='active'
      where pharmacy_id=p_pharmacy_id and role='pharmacy_owner';
  elsif p_decision='rejected' then
    update public.pharmacies set status='pending' where id=p_pharmacy_id;
    update public.pharmacy_members set status='pending'
      where pharmacy_id=p_pharmacy_id and role='pharmacy_owner';
  end if;

  insert into public.audit_logs(pharmacy_id,actor_id,action,entity_type,entity_id,details)
  values (
    p_pharmacy_id,(select auth.uid()),'pharmacy_application_'||p_decision,
    'pharmacy_application',p_pharmacy_id,
    jsonb_build_object('previous_status',v_application.status,'new_status',p_decision,'reason',p_reason)
  );

  return jsonb_build_object('success',true,'status',p_decision,'pharmacy_id',p_pharmacy_id);
end;
$$;
revoke all on function public.review_pharmacy_application(uuid,text,text) from public, anon;
grant execute on function public.review_pharmacy_application(uuid,text,text) to authenticated;
