-- KANAWA SOFT FARMACIA PRO
-- RASCUNHO PARA REVISÃO — NÃO EXECUTAR EM PRODUÇÃO SEM APROVAÇÃO.
-- Substitui o corpo da RPC actual sem alterar a assinatura de 8 parâmetros.
-- Itens antigos sem sale_unit_type são interpretados como UNIT para compatibilidade.

create or replace function public.complete_pharmacy_sale(
 p_pharmacy_id uuid,p_items jsonb,p_payment_method text,p_discount numeric default 0,p_tax numeric default 0,
 p_customer_id uuid default null,p_prescription_id uuid default null,p_notes text default null
) returns jsonb
language plpgsql security invoker set search_path='' as $$
declare
 v_item jsonb; v_product record; v_batch record; v_rx public.prescriptions%rowtype;
 v_qty numeric(14,3); v_factor integer; v_base_qty numeric(14,3); v_remaining numeric(14,3);
 v_take numeric(14,3); v_line_qty numeric(14,3); v_line_total numeric(14,2); v_item_total numeric(14,2);
 v_remaining_total numeric(14,2); v_unit_type text; v_unit_price numeric(12,2); v_legacy_unit boolean;
 v_subtotal numeric(14,2):=0; v_total numeric(14,2);
 v_sale_id uuid:=gen_random_uuid(); v_sale_number text; v_cash_session_id uuid;
begin
 if auth.uid() is null then raise exception 'Autenticação obrigatória.'; end if;
 if not private.has_pharmacy_role(p_pharmacy_id,array['pharmacy_owner','pharmacy_admin','pharmacist','pharmacy_technician','cashier']::text[])
    and not private.is_platform_admin() then raise exception 'Sem permissão para registar vendas.'; end if;
 if jsonb_typeof(p_items)<>'array' or jsonb_array_length(p_items)=0 then raise exception 'Adicione produtos à venda.'; end if;
 if coalesce(p_discount,0)<0 or coalesce(p_tax,0)<0 then raise exception 'Desconto e imposto não podem ser negativos.'; end if;
 if p_payment_method is null or p_payment_method not in ('cash','card','transfer','multicaixa_express','other') then
   raise exception 'Método de pagamento inválido.';
 end if;
 if p_customer_id is not null and not exists(
   select 1 from public.customers c where c.id=p_customer_id and c.pharmacy_id=p_pharmacy_id
 ) then raise exception 'Cliente não pertence a esta farmácia.'; end if;

 if p_prescription_id is not null then
   select * into v_rx from public.prescriptions r
   where r.id=p_prescription_id and r.pharmacy_id=p_pharmacy_id
     and r.status in ('registered','partially_dispensed') for share;
   if not found then raise exception 'Receita inválida ou indisponível.'; end if;
 end if;

 if p_payment_method='cash' then
   select cs.id into v_cash_session_id from public.cash_sessions cs
   where cs.pharmacy_id=p_pharmacy_id and cs.status='open'
   order by cs.opened_at desc limit 1 for update;
   if v_cash_session_id is null then raise exception 'Abra um turno de caixa antes de vender em numerário.'; end if;
 end if;

 -- Primeira passagem: preço, factor, autorização documental e subtotal no servidor.
 for v_item in select value from jsonb_array_elements(p_items) loop
   if coalesce(v_item->>'product_id','')='' then raise exception 'Produto inválido no carrinho.'; end if;
   v_qty:=nullif(v_item->>'quantity','')::numeric;
   if coalesce(v_qty,0)<=0 then raise exception 'A quantidade deve ser superior a zero.'; end if;
   v_legacy_unit:=nullif(v_item->>'sale_unit_type','') is null;
   v_unit_type:=upper(coalesce(nullif(v_item->>'sale_unit_type',''),'UNIT'));
   select p.id,p.name,p.sale_price,p.blister_sale_price,p.unit_sale_price,p.requires_prescription,
          p.is_psychotropic,p.units_per_box,p.blisters_per_box
     into v_product from public.products p
     where p.id=(v_item->>'product_id')::uuid and p.pharmacy_id=p_pharmacy_id and p.active=true for share;
   if not found then raise exception 'Produto não encontrado ou inactivo.'; end if;

   if v_legacy_unit then
     v_factor:=1; v_unit_price:=coalesce(v_product.unit_sale_price,v_product.sale_price);
   elsif v_unit_type='BOX' then
     v_factor:=v_product.units_per_box; v_unit_price:=v_product.sale_price;
   elsif v_unit_type='BLISTER' then
     v_factor:=v_product.units_per_box/v_product.blisters_per_box; v_unit_price:=v_product.blister_sale_price;
   elsif v_unit_type='UNIT' then
     v_factor:=1; v_unit_price:=v_product.unit_sale_price;
   else raise exception 'Apresentação de venda inválida.'; end if;
   if v_factor<1 then raise exception 'Factor de conversão inválido.'; end if;
   if v_unit_price is null or v_unit_price<0 then
     raise exception 'Defina o preço de venda para a apresentação seleccionada (%).',v_unit_type;
   end if;
   if (v_product.requires_prescription or v_product.is_psychotropic) and p_prescription_id is null then
     raise exception 'O produto % exige receita médica.',v_product.name;
   end if;
   if v_product.is_psychotropic and (
      nullif(trim(v_rx.prescriber_license_number),'') is null
      or nullif(trim(v_rx.patient_id_number),'') is null
   ) then
     raise exception 'Psicotrópico exige número da Ordem dos Médicos e BI/Passaporte do paciente.';
   end if;
   v_subtotal:=v_subtotal+round(v_qty*v_unit_price,2);
 end loop;

 if coalesce(p_discount,0)>v_subtotal then raise exception 'O desconto excede o subtotal.'; end if;
 v_total:=round(v_subtotal-coalesce(p_discount,0)+coalesce(p_tax,0),2);
 v_sale_number:='V-'||to_char(current_timestamp at time zone 'Africa/Luanda','YYYYMMDD-HH24MISS')||'-'||upper(substr(replace(v_sale_id::text,'-',''),1,6));

 insert into public.sales(id,pharmacy_id,sale_number,customer_id,status,subtotal,discount,tax,total,payment_method,notes,sold_by)
 values(v_sale_id,p_pharmacy_id,v_sale_number,p_customer_id,'completed',v_subtotal,coalesce(p_discount,0),
        coalesce(p_tax,0),v_total,p_payment_method,p_notes,auth.uid());

 -- Segunda passagem: FEFO estrito e baixa sempre na unidade-base.
 for v_item in select value from jsonb_array_elements(p_items) loop
   v_qty:=(v_item->>'quantity')::numeric;
   v_legacy_unit:=nullif(v_item->>'sale_unit_type','') is null;
   v_unit_type:=upper(coalesce(nullif(v_item->>'sale_unit_type',''),'UNIT'));
   select p.id,p.name,p.sale_price,p.blister_sale_price,p.unit_sale_price,p.requires_expiry,
          p.units_per_box,p.blisters_per_box
     into v_product from public.products p
     where p.id=(v_item->>'product_id')::uuid and p.pharmacy_id=p_pharmacy_id and p.active=true;
   if v_legacy_unit then
     v_factor:=1; v_unit_price:=coalesce(v_product.unit_sale_price,v_product.sale_price);
   elsif v_unit_type='BOX' then
     v_factor:=v_product.units_per_box; v_unit_price:=v_product.sale_price;
   elsif v_unit_type='BLISTER' then
     v_factor:=v_product.units_per_box/v_product.blisters_per_box; v_unit_price:=v_product.blister_sale_price;
   else
     v_factor:=1; v_unit_price:=v_product.unit_sale_price;
   end if;
   v_base_qty:=v_qty*v_factor;
   v_remaining:=v_base_qty;
   v_item_total:=round(v_qty*v_unit_price,2);
   v_remaining_total:=v_item_total;

   for v_batch in
     select b.id,b.quantity
     from public.product_batches b
     where b.pharmacy_id=p_pharmacy_id and b.product_id=v_product.id and b.quantity>0
       and (
         b.expiry_date>current_date
         or (b.expiry_date is null and not v_product.requires_expiry)
       )
     order by b.expiry_date asc nulls last,b.created_at,b.id
     for update
   loop
     exit when v_remaining<=0;
     v_take:=least(v_remaining,v_batch.quantity);
     v_line_qty:=v_take/v_factor;
     if v_take>=v_remaining then
       v_line_total:=v_remaining_total;
     else
       v_line_total:=round(v_line_qty*v_unit_price,2);
     end if;
     update public.product_batches set quantity=quantity-v_take where id=v_batch.id;
     insert into public.sale_items(
       pharmacy_id,sale_id,product_id,batch_id,product_name,quantity,unit_price,discount,line_total,
       sale_unit_type,base_units_deducted
     ) values(
       p_pharmacy_id,v_sale_id,v_product.id,v_batch.id,v_product.name,v_line_qty,v_unit_price,0,v_line_total,
       v_unit_type,v_take
     );
     insert into public.stock_movements(
       pharmacy_id,product_id,batch_id,movement_type,quantity,unit_cost,reference_type,reference_id,notes,created_by
     ) values(
       p_pharmacy_id,v_product.id,v_batch.id,'sale',v_take,0,'sale',v_sale_id,'Venda '||v_sale_number,auth.uid()
     );
     v_remaining:=v_remaining-v_take;
     v_remaining_total:=v_remaining_total-v_line_total;
   end loop;
   if v_remaining>0 then
     raise exception 'Stock insuficiente ou lotes expirados para % (unidades-base em falta: %).',v_product.name,v_remaining;
   end if;
 end loop;

 if v_cash_session_id is not null then
   insert into public.cash_movements(pharmacy_id,session_id,movement_type,amount,description,created_by)
   values(p_pharmacy_id,v_cash_session_id,'sale',v_total,'Venda '||v_sale_number,auth.uid());
 end if;
 insert into public.audit_logs(pharmacy_id,actor_id,action,entity_type,entity_id,details)
 values(p_pharmacy_id,auth.uid(),'complete','sale',v_sale_id,
   jsonb_build_object('sale_number',v_sale_number,'total',v_total,'payment_method',p_payment_method,
                      'stock_unit','base_unit'));
 return jsonb_build_object('sale_id',v_sale_id,'sale_number',v_sale_number,'subtotal',v_subtotal,
   'discount',coalesce(p_discount,0),'tax',coalesce(p_tax,0),'total',v_total);
end;
$$;

revoke all on function public.complete_pharmacy_sale(uuid,jsonb,text,numeric,numeric,uuid,uuid,text) from public,anon;
grant execute on function public.complete_pharmacy_sale(uuid,jsonb,text,numeric,numeric,uuid,uuid,text) to authenticated;
comment on function public.complete_pharmacy_sale(uuid,jsonb,text,numeric,numeric,uuid,uuid,text)
 is 'Venda atómica, validação farmacêutica, fraccionamento, FEFO estrito e stock em unidade-base.';

-- Fecha a transição: os novos registos passam a exigir a unidade-base calculada.
-- A compatibilidade com o POS antigo é preservada pelo fallback UNIT no JSON.
update public.sale_items
set base_units_deducted=quantity
where base_units_deducted is null or base_units_deducted=0;

alter table public.sale_items
  alter column base_units_deducted set not null,
  alter column base_units_deducted drop default,
  alter column sale_unit_type set default 'BOX';

do $
begin
  if not exists (select 1 from pg_constraint where conname='sale_items_base_units_positive_ck' and conrelid='public.sale_items'::regclass) then
    alter table public.sale_items add constraint sale_items_base_units_positive_ck check (base_units_deducted > 0);
  end if;
end $;

