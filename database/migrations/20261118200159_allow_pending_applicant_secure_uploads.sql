
create or replace function private.is_pharmacy_applicant(p_pharmacy_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.pharmacy_members pm
    join public.pharmacies p on p.id = pm.pharmacy_id
    where pm.pharmacy_id = p_pharmacy_id
      and pm.user_id = (select auth.uid())
      and pm.role = 'pharmacy_owner'
      and pm.status = 'pending'
      and p.status = 'pending'
  );
$$;

drop policy if exists pharmacies_select_member on public.pharmacies;
create policy pharmacies_select_member on public.pharmacies
for select to authenticated
using (
  private.is_pharmacy_member(id)
  or private.is_pharmacy_applicant(id)
  or private.is_platform_admin()
);

drop policy if exists pharmacy_application_insert on public.pharmacy_applications;
create policy pharmacy_application_insert on public.pharmacy_applications
for insert to authenticated
with check (
  status in ('draft','documents_pending')
  and (private.has_pharmacy_role(pharmacy_id,array['pharmacy_owner'])
       or private.is_pharmacy_applicant(pharmacy_id))
);

drop policy if exists pharmacy_application_select on public.pharmacy_applications;
create policy pharmacy_application_select on public.pharmacy_applications
for select to authenticated
using (
  private.has_pharmacy_role(pharmacy_id,array['pharmacy_owner','pharmacy_admin'])
  or private.is_pharmacy_applicant(pharmacy_id)
  or private.is_platform_admin()
);

drop policy if exists pharmacy_application_update on public.pharmacy_applications;
create policy pharmacy_application_update on public.pharmacy_applications
for update to authenticated
using (
  private.is_platform_admin()
  or (
    (private.has_pharmacy_role(pharmacy_id,array['pharmacy_owner','pharmacy_admin'])
     or private.is_pharmacy_applicant(pharmacy_id))
    and status in ('draft','documents_pending','rejected')
  )
)
with check (
  private.is_platform_admin()
  or (
    (private.has_pharmacy_role(pharmacy_id,array['pharmacy_owner','pharmacy_admin'])
     or private.is_pharmacy_applicant(pharmacy_id))
    and status in ('draft','documents_pending','rejected','submitted')
  )
);

drop policy if exists pharmacy_documents_insert on public.pharmacy_documents;
create policy pharmacy_documents_insert on public.pharmacy_documents
for insert to authenticated
with check (
  uploaded_by = (select auth.uid())
  and status = 'pending'
  and (private.has_pharmacy_role(pharmacy_id,array['pharmacy_owner','pharmacy_admin'])
       or private.is_pharmacy_applicant(pharmacy_id))
);

drop policy if exists pharmacy_documents_select on public.pharmacy_documents;
create policy pharmacy_documents_select on public.pharmacy_documents
for select to authenticated
using (
  private.is_platform_admin()
  or private.has_pharmacy_role(pharmacy_id,array['pharmacy_owner','pharmacy_admin'])
  or private.is_pharmacy_applicant(pharmacy_id)
);

drop policy if exists pharmacy_documents_delete on public.pharmacy_documents;
create policy pharmacy_documents_delete on public.pharmacy_documents
for delete to authenticated
using (
  private.is_platform_admin()
  or private.has_pharmacy_role(pharmacy_id,array['pharmacy_owner'])
  or private.is_pharmacy_applicant(pharmacy_id)
);

drop policy if exists pharmacy_documents_update on public.pharmacy_documents;
create policy pharmacy_documents_update on public.pharmacy_documents
for update to authenticated
using (
  private.is_platform_admin()
  or private.has_pharmacy_role(pharmacy_id,array['pharmacy_owner','pharmacy_admin'])
  or private.is_pharmacy_applicant(pharmacy_id)
)
with check (
  private.is_platform_admin()
  or (
    (private.has_pharmacy_role(pharmacy_id,array['pharmacy_owner','pharmacy_admin'])
     or private.is_pharmacy_applicant(pharmacy_id))
    and status = 'pending'
    and reviewed_by is null
    and reviewed_at is null
  )
);

drop policy if exists pharmacy_legal_docs_upload on storage.objects;
create policy pharmacy_legal_docs_upload on storage.objects
for insert to authenticated
with check (
  bucket_id = 'pharmacy-legal-documents'
  and (storage.foldername(name))[2] = (select auth.uid())::text
  and (
    private.has_pharmacy_role(((storage.foldername(name))[1])::uuid,array['pharmacy_owner','pharmacy_admin'])
    or private.is_pharmacy_applicant(((storage.foldername(name))[1])::uuid)
  )
);

drop policy if exists pharmacy_legal_docs_read on storage.objects;
create policy pharmacy_legal_docs_read on storage.objects
for select to authenticated
using (
  bucket_id = 'pharmacy-legal-documents'
  and (
    private.is_platform_admin()
    or private.has_pharmacy_role(((storage.foldername(name))[1])::uuid,array['pharmacy_owner','pharmacy_admin'])
    or private.is_pharmacy_applicant(((storage.foldername(name))[1])::uuid)
  )
);

drop policy if exists pharmacy_legal_docs_delete on storage.objects;
create policy pharmacy_legal_docs_delete on storage.objects
for delete to authenticated
using (
  bucket_id = 'pharmacy-legal-documents'
  and (
    private.is_platform_admin()
    or private.has_pharmacy_role(((storage.foldername(name))[1])::uuid,array['pharmacy_owner'])
    or private.is_pharmacy_applicant(((storage.foldername(name))[1])::uuid)
  )
);

drop policy if exists pharmacy_legal_docs_update on storage.objects;
create policy pharmacy_legal_docs_update on storage.objects
for update to authenticated
using (
  bucket_id = 'pharmacy-legal-documents'
  and (
    private.has_pharmacy_role(((storage.foldername(name))[1])::uuid,array['pharmacy_owner','pharmacy_admin'])
    or private.is_pharmacy_applicant(((storage.foldername(name))[1])::uuid)
  )
)
with check (
  bucket_id = 'pharmacy-legal-documents'
  and (storage.foldername(name))[2] = (select auth.uid())::text
  and (
    private.has_pharmacy_role(((storage.foldername(name))[1])::uuid,array['pharmacy_owner','pharmacy_admin'])
    or private.is_pharmacy_applicant(((storage.foldername(name))[1])::uuid)
  )
);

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
  if not (private.has_pharmacy_role(p_pharmacy_id,array['pharmacy_owner'])
          or private.is_pharmacy_applicant(p_pharmacy_id)) then
    raise exception 'Sem permissão para submeter esta candidatura.';
  end if;
  select array_agg(req.document_type) into v_missing
  from unnest(array[
    'Certidão comercial','Cartão de contribuinte / NIF','Alvará ou licença',
    'BI do representante','Documento do director técnico'
  ]) req(document_type)
  where not exists (
    select 1 from public.pharmacy_documents d
    where d.pharmacy_id=p_pharmacy_id and d.document_type=req.document_type
      and d.status <> 'rejected'
  );
  if coalesce(array_length(v_missing,1),0)>0 then
    raise exception 'Documentos em falta: %',array_to_string(v_missing,'; ');
  end if;
  update public.pharmacy_applications
     set status='submitted',submitted_at=now()
   where pharmacy_id=p_pharmacy_id and status in ('draft','documents_pending','rejected')
   returning * into v_application;
  if not found then raise exception 'A candidatura não existe ou não pode ser submetida neste estado.'; end if;
  return jsonb_build_object('success',true,'status',v_application.status,'submitted_at',v_application.submitted_at);
end;
$$;
revoke all on function public.submit_pharmacy_application(uuid) from public, anon;
grant execute on function public.submit_pharmacy_application(uuid) to authenticated;
