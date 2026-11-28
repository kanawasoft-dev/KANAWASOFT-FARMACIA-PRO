-- KANAWA SOFT FARMACIA PRO
-- RASCUNHO PARA REVISÃO — NÃO EXECUTAR EM PRODUÇÃO SEM APROVAÇÃO.
-- Adições farmacêuticas, unidade-base de stock, rastreio fiscal e recepção convertida.
-- Ordem de implementação: aplicar esta migração e, de seguida, o ficheiro
-- complete_pharmacy_sale_v2.sql na mesma janela de manutenção. Os defaults
-- transitórios preservam o POS antigo durante a curta transição.

begin;

alter table public.products
  add column if not exists requires_expiry boolean not null default true,
  add column if not exists is_psychotropic boolean not null default false,
  add column if not exists dosage text,
  add column if not exists pharmaceutical_form text,
  add column if not exists manufacturer text,
  add column if not exists units_per_box integer not null default 1,
  add column if not exists blisters_per_box integer not null default 1,
  add column if not exists blister_sale_price numeric(12,2),
  add column if not exists unit_sale_price numeric(12,2),
  add column if not exists tax_code varchar(10) not null default 'ISE',
  add column if not exists tax_exemption_code varchar(10);

do $$
begin
  if not exists (select 1 from pg_constraint where conname='products_units_per_box_ck' and conrelid='public.products'::regclass) then
    alter table public.products add constraint products_units_per_box_ck check (units_per_box >= 1);
  end if;
  if not exists (select 1 from pg_constraint where conname='products_blisters_per_box_ck' and conrelid='public.products'::regclass) then
    alter table public.products add constraint products_blisters_per_box_ck check (blisters_per_box >= 1);
  end if;
  if not exists (select 1 from pg_constraint where conname='products_box_blister_divisibility_ck' and conrelid='public.products'::regclass) then
    alter table public.products add constraint products_box_blister_divisibility_ck
      check (units_per_box % blisters_per_box = 0);
  end if;
  if not exists (select 1 from pg_constraint where conname='products_blister_sale_price_ck' and conrelid='public.products'::regclass) then
    alter table public.products add constraint products_blister_sale_price_ck
      check (blister_sale_price is null or blister_sale_price >= 0);
  end if;
  if not exists (select 1 from pg_constraint where conname='products_unit_sale_price_ck' and conrelid='public.products'::regclass) then
    alter table public.products add constraint products_unit_sale_price_ck
      check (unit_sale_price is null or unit_sale_price >= 0);
  end if;
end $$;

-- Não alterar silenciosamente lotes antigos sem validade. Se existirem, a revisão
-- deve decidir como classificá-los antes de tornar a regra obrigatória.
do $$
begin
  if exists (
    select 1 from public.product_batches b
    join public.products p on p.id=b.product_id and p.pharmacy_id=b.pharmacy_id
    where b.expiry_date is null
  ) then
    raise exception 'Existem lotes sem validade. Classifique-os antes de activar requires_expiry=true.';
  end if;
end $$;

create or replace function private.guard_product_batch_expiry()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
declare v_requires_expiry boolean;
begin
  select p.requires_expiry into v_requires_expiry
  from public.products p
  where p.id=new.product_id and p.pharmacy_id=new.pharmacy_id;
  if not found then raise exception 'Produto/lote não pertence à farmácia indicada.'; end if;
  if coalesce(v_requires_expiry,true) and new.expiry_date is null then
    raise exception 'Este produto exige data de validade no lote.';
  end if;
  return new;
end;
$$;

drop trigger if exists trg_product_batch_expiry_required on public.product_batches;
create trigger trg_product_batch_expiry_required
before insert or update of product_id, pharmacy_id, expiry_date
on public.product_batches
for each row execute function private.guard_product_batch_expiry();

create or replace function private.guard_product_expiry_mode()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
begin
  if new.requires_expiry and exists (
    select 1 from public.product_batches b
    where b.product_id=new.id and b.pharmacy_id=new.pharmacy_id and b.expiry_date is null
  ) then
    raise exception 'Não é possível exigir validade enquanto existirem lotes sem validade.';
  end if;
  return new;
end;
$$;

drop trigger if exists trg_product_expiry_mode on public.products;
create trigger trg_product_expiry_mode
before update of requires_expiry on public.products
for each row execute function private.guard_product_expiry_mode();

alter table public.prescriptions
  add column if not exists prescriber_license_number varchar(50),
  add column if not exists patient_id_number varchar(50),
  add column if not exists prescription_file_path text,
  add column if not exists sale_id uuid;

do $$
begin
  if not exists (select 1 from pg_constraint where conname='prescriptions_sale_id_fkey' and conrelid='public.prescriptions'::regclass) then
    alter table public.prescriptions add constraint prescriptions_sale_id_fkey
      foreign key (sale_id) references public.sales(id) on delete set null;
  end if;
end $$;

alter table public.sale_items
  add column if not exists sale_unit_type varchar(15) not null default 'UNIT',
  add column if not exists base_units_deducted numeric(12,3);

update public.sale_items
set base_units_deducted=quantity
where base_units_deducted is null or base_units_deducted=0;

do $$
begin
  if not exists (select 1 from pg_constraint where conname='sale_items_sale_unit_type_ck' and conrelid='public.sale_items'::regclass) then
    alter table public.sale_items add constraint sale_items_sale_unit_type_ck
      check (sale_unit_type in ('BOX','BLISTER','UNIT'));
  end if;
  if not exists (select 1 from pg_constraint where conname='sale_items_base_units_nonnegative_ck' and conrelid='public.sale_items'::regclass) then
    alter table public.sale_items add constraint sale_items_base_units_nonnegative_ck
      check (base_units_deducted >= 0);
  end if;
end $$;

alter table public.sales
  add column if not exists fiscal_status varchar(20) not null default 'PENDING',
  add column if not exists fiscal_document_id uuid,
  add column if not exists fiscal_document_no varchar(50),
  add column if not exists fiscal_hash_4_chars varchar(4),
  add column if not exists fiscal_error_message text;

do $$
begin
  if not exists (select 1 from pg_constraint where conname='sales_fiscal_status_ck' and conrelid='public.sales'::regclass) then
    alter table public.sales add constraint sales_fiscal_status_ck
      check (fiscal_status in ('PENDING','ISSUED','FAILED','CANCELLED'));
  end if;
  if not exists (select 1 from pg_constraint where conname='sales_fiscal_hash_4_chars_ck' and conrelid='public.sales'::regclass) then
    alter table public.sales add constraint sales_fiscal_hash_4_chars_ck
      check (fiscal_hash_4_chars is null or fiscal_hash_4_chars ~ '^[A-Za-z0-9]{4}$');
  end if;
end $$;

-- A recepção antiga guardava quantity directamente no lote. Registos históricos
-- são tratados como UNIT para preservar a quantidade já contabilizada.
alter table public.purchase_items
  add column if not exists purchase_unit_type varchar(15) not null default 'UNIT',
  add column if not exists base_units_received numeric(14,3) not null default 0;

update public.purchase_items
set base_units_received=quantity
where base_units_received=0;

do $$
begin
  if not exists (select 1 from pg_constraint where conname='purchase_items_unit_type_ck' and conrelid='public.purchase_items'::regclass) then
    alter table public.purchase_items add constraint purchase_items_unit_type_ck
      check (purchase_unit_type in ('BOX','BLISTER','UNIT'));
  end if;
  if not exists (select 1 from pg_constraint where conname='purchase_items_base_units_ck' and conrelid='public.purchase_items'::regclass) then
    alter table public.purchase_items add constraint purchase_items_base_units_ck
      check (base_units_received > 0);
  end if;
end $$;

-- Mantém a assinatura da RPC de recepção actual. Sem purchase_unit_type no JSON,
-- interpreta a quantidade como UNIT, preservando o comportamento do frontend antigo.
create or replace function public.receive_pharmacy_purchase(
 p_pharmacy_id uuid,p_supplier_id uuid,p_items jsonb,p_tax numeric default 0,
 p_invoice_number text default null,p_notes text default null
) returns jsonb
language plpgsql security invoker set search_path='' as $$
declare
 v_item jsonb; v_product record; v_qty numeric(14,3); v_cost numeric(14,2);
 v_factor integer; v_base_qty numeric(14,3); v_unit_type text;
 v_subtotal numeric(14,2):=0; v_total numeric(14,2); v_purchase_id uuid:=gen_random_uuid();
 v_number text; v_lot text; v_expiry date; v_batch_id uuid;
begin
 if auth.uid() is null then raise exception 'Autenticação obrigatória.'; end if;
 if not private.has_pharmacy_role(p_pharmacy_id,array['pharmacy_owner','pharmacy_admin','pharmacist','stock_manager']::text[])
    and not private.is_platform_admin() then raise exception 'Sem permissão para receber compras.'; end if;
 if jsonb_typeof(p_items)<>'array' or jsonb_array_length(p_items)=0 then raise exception 'Adicione produtos à compra.'; end if;
 if coalesce(p_tax,0)<0 then raise exception 'Imposto inválido.'; end if;
 if p_supplier_id is not null and not exists(select 1 from public.suppliers s where s.id=p_supplier_id and s.pharmacy_id=p_pharmacy_id) then
   raise exception 'Fornecedor inválido para esta farmácia.';
 end if;

 for v_item in select value from jsonb_array_elements(p_items) loop
  v_qty:=nullif(v_item->>'quantity','')::numeric;
  v_cost:=nullif(v_item->>'unit_cost','')::numeric;
  v_unit_type:=upper(coalesce(nullif(v_item->>'purchase_unit_type',''),'UNIT'));
  if coalesce(v_qty,0)<=0 or coalesce(v_cost,-1)<0 then raise exception 'Quantidade ou custo inválido.'; end if;
  select p.id,p.name,p.requires_expiry,p.units_per_box,p.blisters_per_box
    into v_product from public.products p
    where p.id=(v_item->>'product_id')::uuid and p.pharmacy_id=p_pharmacy_id and p.active=true for share;
  if not found then raise exception 'Produto não encontrado ou inactivo.'; end if;
  if v_unit_type='BOX' then v_factor:=v_product.units_per_box;
  elsif v_unit_type='BLISTER' then v_factor:=v_product.units_per_box/v_product.blisters_per_box;
  elsif v_unit_type='UNIT' then v_factor:=1;
  else raise exception 'Unidade de compra inválida.'; end if;
  if v_factor<1 then raise exception 'Factor de conversão inválido.'; end if;
  v_lot:=trim(coalesce(v_item->>'lot_number',''));
  if v_lot='' then raise exception 'Número do lote obrigatório.'; end if;
  v_expiry:=nullif(v_item->>'expiry_date','')::date;
  if v_product.requires_expiry and v_expiry is null then raise exception 'Este medicamento exige validade.'; end if;
  if v_expiry is not null and v_expiry<=current_date then raise exception 'Não é permitido receber lote expirado ou que expire hoje.'; end if;
  v_subtotal:=v_subtotal+round(v_qty*v_cost,2);
 end loop;

 v_total:=round(v_subtotal+coalesce(p_tax,0),2);
 v_number:='C-'||to_char(current_timestamp at time zone 'Africa/Luanda','YYYYMMDD-HH24MISS')||'-'||upper(substr(replace(v_purchase_id::text,'-',''),1,6));
 insert into public.purchases(id,pharmacy_id,purchase_number,supplier_id,status,subtotal,tax,total,invoice_number,notes,purchased_by)
 values(v_purchase_id,p_pharmacy_id,v_number,p_supplier_id,'received',v_subtotal,coalesce(p_tax,0),v_total,p_invoice_number,p_notes,auth.uid());

 for v_item in select value from jsonb_array_elements(p_items) loop
  v_qty:=(v_item->>'quantity')::numeric; v_cost:=(v_item->>'unit_cost')::numeric;
  v_unit_type:=upper(coalesce(nullif(v_item->>'purchase_unit_type',''),'UNIT'));
  select p.id,p.name,p.units_per_box,p.blisters_per_box
    into v_product from public.products p
    where p.id=(v_item->>'product_id')::uuid and p.pharmacy_id=p_pharmacy_id and p.active=true;
  if v_unit_type='BOX' then v_factor:=v_product.units_per_box;
  elsif v_unit_type='BLISTER' then v_factor:=v_product.units_per_box/v_product.blisters_per_box;
  else v_factor:=1; end if;
  v_base_qty:=v_qty*v_factor;
  v_lot:=trim(v_item->>'lot_number'); v_expiry:=nullif(v_item->>'expiry_date','')::date;
  insert into public.purchase_items(
    pharmacy_id,purchase_id,product_id,product_name,quantity,unit_cost,line_total,lot_number,expiry_date,
    purchase_unit_type,base_units_received
  ) values(
    p_pharmacy_id,v_purchase_id,v_product.id,v_product.name,v_qty,v_cost,round(v_qty*v_cost,2),v_lot,v_expiry,
    v_unit_type,v_base_qty
  );
  insert into public.product_batches(pharmacy_id,product_id,supplier_id,lot_number,expiry_date,quantity)
  values(p_pharmacy_id,v_product.id,p_supplier_id,v_lot,v_expiry,v_base_qty)
  on conflict(pharmacy_id,product_id,lot_number) do update
    set quantity=public.product_batches.quantity+excluded.quantity,
        expiry_date=coalesce(public.product_batches.expiry_date,excluded.expiry_date),
        supplier_id=coalesce(excluded.supplier_id,public.product_batches.supplier_id)
  returning id into v_batch_id;
  insert into public.stock_movements(pharmacy_id,product_id,batch_id,movement_type,quantity,unit_cost,reference_type,reference_id,notes,created_by)
  values(p_pharmacy_id,v_product.id,v_batch_id,'purchase',v_base_qty,round(v_cost/v_factor,2),'purchase',v_purchase_id,'Recepção '||v_number,auth.uid());
  update public.products set cost_price=round(v_cost/v_factor,2),updated_at=now()
    where id=v_product.id and pharmacy_id=p_pharmacy_id;
 end loop;

 insert into public.audit_logs(pharmacy_id,actor_id,action,entity_type,entity_id,details)
 values(p_pharmacy_id,auth.uid(),'receive','purchase',v_purchase_id,
   jsonb_build_object('purchase_number',v_number,'total',v_total,'items',jsonb_array_length(p_items)));
 return jsonb_build_object('purchase_id',v_purchase_id,'purchase_number',v_number,'subtotal',v_subtotal,'tax',coalesce(p_tax,0),'total',v_total);
end;
$$;

revoke all on function public.receive_pharmacy_purchase(uuid,uuid,jsonb,numeric,text,text) from public,anon;
grant execute on function public.receive_pharmacy_purchase(uuid,uuid,jsonb,numeric,text,text) to authenticated;

comment on column public.product_batches.quantity is
  'Stock na unidade-base dispensável mais pequena; entradas e saídas devem converter a unidade comercial.';
comment on column public.purchase_items.base_units_received is
  'Quantidade convertida para a unidade-base; purchase_items.quantity conserva a quantidade comercial recebida.';

commit;
