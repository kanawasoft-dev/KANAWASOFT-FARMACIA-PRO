/* KANAWA SOFT FARMACIA PRO — painel operacional multiempresa.
   Persistência real no Supabase; o RLS do PostgreSQL é a fronteira de segurança.
   Não guardar registos operacionais em localStorage. */
(() => {
  "use strict";
  const sb=window.KANAWA_SUPABASE, ctx=window.KANAWA_PHARMACY_CONTEXT;
  const $=(s,r=document)=>r.querySelector(s), esc=v=>String(v??"").replace(/[&<>"']/g,c=>({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]));
  if(!sb||!ctx?.pharmacy_id){$("#content").innerHTML="<div class='notice'>Sessão de farmácia inválida. Termine sessão e volte a entrar.</div>";return;}
  const pharmacyId=ctx.pharmacy_id, role=ctx.role, pharmacy=ctx.pharmacies;
  const currency=new Intl.NumberFormat("pt-AO",{style:"currency",currency:pharmacy.currency_code||"AOA",maximumFractionDigits:0});
  const money=v=>currency.format(Number(v)||0), date=v=>v?new Date(v).toLocaleDateString("pt-AO"):"—";
  const state={page:"dashboard",data:{},profile:null,loading:false,cart:[],purchaseCart:[],lastSale:null};
  const modules=[
    ["dashboard","▦","Painel"],["sales","▣","Vendas / POS"],["products","▤","Medicamentos"],["stock","▥","Stock"],
    ["batches","◷","Lotes e validade"],["purchases","⇩","Compras"],["suppliers","♧","Fornecedores"],["customers","♙","Clientes"],
    ["prescriptions","✚","Receitas médicas"],["cash","◉","Caixa e turnos"],["finance","▱","Finanças"],
    ["employees","♟","Funcionários"],["users","⚿","Utilizadores"],["reports","▧","Relatórios"],["settings","⚙","Configurações"],["audit","◎","Auditoria"]
  ];
  const cfg={
    products:{table:"products",title:"Medicamentos e produtos",desc:"Catálogo de medicamentos, preços e requisitos de receita.",fields:[["sku","Código / SKU","text",1],["name","Nome comercial","text",1],["generic_name","Princípio activo","text"],["category","Categoria","text",1],["unit","Unidade","text"],["barcode","Código de barras","text"],["cost_price","Preço de custo (Kz)","number"],["sale_price","Preço de venda (Kz)","number",1],["min_stock","Stock mínimo","number"],["requires_prescription","Exige receita?","checkbox"],["active","Activo?","checkbox"]],cols:[["sku","Código"],["name","Produto"],["category","Categoria"],["sale_price","Preço"],["stock","Stock"],["active","Activo"]]},
    suppliers:{table:"suppliers",title:"Fornecedores",desc:"Cadastro e contactos de fornecedores.",fields:[["name","Nome / empresa","text",1],["nif","NIF","text"],["phone","Telefone","tel"],["email","E-mail","email"],["address","Morada","text"],["notes","Observações","textarea"]],cols:[["name","Fornecedor"],["nif","NIF"],["phone","Telefone"],["email","E-mail"]]},
    customers:{table:"customers",title:"Clientes",desc:"Ficha de clientes e contactos.",fields:[["full_name","Nome completo","text",1],["phone","Telefone","tel"],["email","E-mail","email"],["nif","NIF","text"],["notes","Observações","textarea"]],cols:[["full_name","Cliente"],["phone","Telefone"],["email","E-mail"],["nif","NIF"]]},
    batches:{table:"product_batches",title:"Lotes e validade",desc:"Rastreabilidade de lote, fornecedor e validade.",fields:[["product_id","ID do produto","text",1],["supplier_id","ID do fornecedor (opcional)","text"],["lot_number","Número do lote","text",1],["expiry_date","Data de validade","date"],["quantity","Quantidade inicial","number",1]],cols:[["product_id","Produto (ID)"],["lot_number","Lote"],["expiry_date","Validade"],["quantity","Quantidade"]]},
    stock:{table:"stock_movements",title:"Movimentos de stock",desc:"Registo auditável de entradas, saídas, perdas e acertos.",fields:[["product_id","ID do produto","text",1],["movement_type","Tipo de movimento","select",1,["adjustment_in","adjustment_out","loss","return"]],["quantity","Quantidade","number",1],["unit_cost","Custo unitário","number"],["notes","Motivo / observações","textarea"]],cols:[["product_id","Produto (ID)"],["movement_type","Movimento"],["quantity","Quantidade"],["notes","Observações"],["created_at","Data"]]},
    sales:{table:"sales",title:"Vendas / POS",desc:"Registo de cabeçalho de vendas. A baixa de stock e os itens devem ser lançados com os respectivos detalhes.",fields:[["sale_number","Número da venda","text",1],["customer_id","ID do cliente (opcional)","text"],["subtotal","Subtotal (Kz)","number",1],["discount","Desconto (Kz)","number"],["tax","Imposto (Kz)","number"],["total","Total (Kz)","number",1],["payment_method","Pagamento","select",1,["cash","card","transfer","multicaixa_express","other"]],["notes","Observações","textarea"]],cols:[["sale_number","Venda"],["status","Estado"],["total","Total"],["payment_method","Pagamento"],["created_at","Data"]],readonly:true},
    purchases:{table:"purchases",title:"Compras",desc:"Registo de documentos de compra e fornecedores.",fields:[["purchase_number","Número da compra","text",1],["supplier_id","ID do fornecedor (opcional)","text"],["invoice_number","N.º da factura","text"],["subtotal","Subtotal (Kz)","number",1],["tax","Imposto (Kz)","number"],["total","Total (Kz)","number",1],["status","Estado","select",1,["draft","ordered","received","cancelled"]],["notes","Observações","textarea"]],cols:[["purchase_number","Documento"],["invoice_number","Factura"],["status","Estado"],["total","Total"],["created_at","Data"]],readonly:true},
    prescriptions:{table:"prescriptions",title:"Receitas médicas",desc:"Registo de receitas e prescritores.",fields:[["prescription_number","Número da receita","text",1],["patient_name","Nome do paciente","text",1],["customer_id","ID do cliente (opcional)","text"],["prescriber_name","Médico prescritor","text"],["issued_on","Data da receita","date"],["notes","Medicamentos / observações","textarea"]],cols:[["prescription_number","Receita"],["patient_name","Paciente"],["prescriber_name","Prescritor"],["issued_on","Data"],["status","Estado"]]},
    finance:{table:"finance_entries",title:"Finanças",desc:"Receitas e despesas da farmácia.",fields:[["entry_type","Tipo","select",1,["income","expense"]],["category","Categoria","text"],["description","Descrição","text",1],["amount","Valor (Kz)","number",1],["reference","Referência","text"],["entry_date","Data","date",1]],cols:[["entry_type","Tipo"],["description","Descrição"],["category","Categoria"],["amount","Valor"],["entry_date","Data"]]},
    employees:{table:"employees",title:"Funcionários",desc:"Cadastro da equipa e funções.",fields:[["full_name","Nome completo","text",1],["job_title","Função","text",1],["phone","Telefone","tel"],["email","E-mail","email"],["status","Estado","select",1,["active","inactive"]]],cols:[["full_name","Funcionário"],["job_title","Função"],["phone","Telefone"],["email","E-mail"],["status","Estado"]]}
  };
  // Permissões de interface por função. O RLS e as RPCs no PostgreSQL continuam a ser a autoridade final.
  const rolePages={
    pharmacy_owner:modules.map(x=>x[0]),
    pharmacy_admin:modules.map(x=>x[0]),
    pharmacist:["dashboard","sales","products","stock","batches","suppliers","customers","prescriptions","cash","reports"],
    pharmacy_technician:["dashboard","products","stock","batches"],
    cashier:["dashboard","sales","customers","cash"],
    stock_manager:["dashboard","products","stock","batches","purchases","suppliers","reports"],
    accountant:["dashboard","purchases","suppliers","finance","cash","reports"]
  };
  const createRoles={
    products:["pharmacy_owner","pharmacy_admin","pharmacist","stock_manager"],
    suppliers:["pharmacy_owner","pharmacy_admin","stock_manager","accountant"],
    customers:["pharmacy_owner","pharmacy_admin","pharmacist","cashier"],
    batches:["pharmacy_owner","pharmacy_admin","pharmacist","stock_manager"],
    stock:["pharmacy_owner","pharmacy_admin","pharmacist","stock_manager"],
    prescriptions:["pharmacy_owner","pharmacy_admin","pharmacist"],
    finance:["pharmacy_owner","pharmacy_admin","accountant"],
    employees:["pharmacy_owner","pharmacy_admin"]
  };
  const canAccess=id=>id==="dashboard"||(rolePages[role]||[]).includes(id);
  const canCreate=id=>(createRoles[id]||[]).includes(role);
  const toast=m=>{const e=document.createElement("div");e.className="toast";e.textContent=m;$("#toastRegion").append(e);setTimeout(()=>e.remove(),3500);};
  const head=(t,d,action="")=>`<div class="page-head"><div><div class="eyebrow">KANAWA SOFT · FARMÁCIA PRO</div><h1>${esc(t)}</h1><p>${esc(d)}</p></div>${action}</div>`;
  const stat=(l,v,n)=>`<div class="stat-card"><div class="stat-top"><span>${l}</span></div><div class="stat-value">${v}</div><div class="stat-note">${n}</div></div>`;
  async function query(table,order="created_at"){const {data,error}=await sb.from(table).select("*").eq("pharmacy_id",pharmacyId).order(order,{ascending:false}).limit(500);if(error)throw error;return data||[];}
  async function load(){
    const tables=["products","suppliers","customers","product_batches","stock_movements","sales","purchases","prescriptions","cash_sessions","cash_movements","finance_entries","employees","audit_logs"];
    const results=await Promise.all(tables.map(t=>query(t)));
    tables.forEach((t,i)=>state.data[t]=results[i]);
    const {data:members,error}=await sb.from("pharmacy_members").select("id,user_id,role,status,created_at").eq("pharmacy_id",pharmacyId).order("created_at",{ascending:false});
    if(error)throw error;state.data.pharmacy_members=members||[];
    const {data:ph,error:phError}=await sb.from("pharmacies").select("id,name,nif,country_code,currency_code,timezone,status").eq("id",pharmacyId).single();
    if(phError)throw phError;state.profile=ph;
  }
  const getRows=id=>state.data[cfg[id]?.table]||[];
  function dashboard(){
    const products=state.data.products||[],sales=state.data.sales||[],batches=state.data.product_batches||[];
    const low=products.filter(p=>Number(p.min_stock||0)>0 && batches.filter(b=>b.product_id===p.id).reduce((n,b)=>n+Number(b.quantity||0),0)<=Number(p.min_stock));
    const expired=batches.filter(b=>b.expiry_date&&new Date(b.expiry_date)<new Date());
    return head("Painel de controlo",`Resumo de ${state.profile?.name||"farmácia"} — dados sincronizados com a base de dados.`)+
    `<div class="stats-grid">${stat("Medicamentos",products.length,"Produtos cadastrados")}${stat("Vendas",sales.length,money(sales.reduce((n,s)=>n+Number(s.total||0),0)))}${stat("Stock baixo",low.length,"Abaixo do mínimo")}${stat("Lotes expirados",expired.length,"Requerem verificação")}</div>
    <div class="dashboard-grid"><section class="panel"><div class="panel-head"><h3>Acesso rápido</h3></div><div class="quick-grid">${[["Nova venda","sales"],["Novo medicamento","products"],["Consultar stock","stock"],["Registar compra","purchases"],["Lotes e validade","batches"],["Relatórios","reports"]].map(([l,id])=>`<button class="quick-action" data-go="${id}"><b>${l}</b><small>Abrir módulo</small></button>`).join("")}</div></section>
    <section class="panel"><div class="panel-head"><h3>Alertas</h3></div>${low.length?low.map(p=>`<div class="alert-row"><b>${esc(p.name)}</b><span class="pill">Stock baixo</span></div>`).join(""):"<div class='empty'>Sem alertas de stock mínimo.</div>"}${expired.length?`<div class="notice">${expired.length} lote(s) expirado(s). Não dispensar sem revisão.</div>`:""}</section></div>`;
  }
  function stockOf(productId){return (state.data.product_batches||[]).filter(b=>b.product_id===productId).reduce((n,b)=>n+Number(b.quantity||0),0);}
  function fmtCell(k,v,row){
    if(k==="stock")return stockOf(row.id);
    if(["sale_price","cost_price","amount","total","subtotal"].includes(k))return money(v);
    if(k==="created_at"||k==="entry_date"||k==="issued_on"||k==="expiry_date")return date(v);
    if(typeof v==="boolean")return v?"Sim":"Não";
    return esc(v??"—");
  }
  function tablePage(id){
    const c=cfg[id],rows=getRows(id);
    const add= c.readonly || !canCreate(id) ? "" : `<button class="btn btn-primary" id="addRecord">＋ Novo registo</button>`;
    return head(c.title,c.desc,add)+`<div class="toolbar"><input class="search" id="tableSearch" placeholder="Pesquisar registos…"><span class="panel-sub">${rows.length} registo(s)</span></div><div class="table-card"><div class="table-wrap"><table><thead><tr>${c.cols.map(x=>`<th>${x[1]}</th>`).join("")}</tr></thead><tbody id="tableBody">${rows.length?rows.map(r=>`<tr>${c.cols.map(([k])=>`<td>${fmtCell(k,r[k],r)}</td>`).join("")}</tr>`).join(""):`<tr><td class="empty" colspan="${c.cols.length}">Sem registos nesta farmácia.</td></tr>`}</tbody></table></div></div>`;
  }
  function availableStock(productId){
    const today=new Date().toISOString().slice(0,10);
    return (state.data.product_batches||[]).filter(b=>b.product_id===productId&&(!b.expiry_date||b.expiry_date>=today)).reduce((n,b)=>n+Number(b.quantity||0),0);
  }
  function posPage(){
    const products=(state.data.products||[]).filter(p=>p.active);
    const customers=state.data.customers||[];
    const prescriptions=(state.data.prescriptions||[]).filter(r=>["registered","partially_dispensed"].includes(r.status));
    const rows=state.cart.map(item=>{
      const p=products.find(x=>x.id===item.product_id);
      return p?'<tr><td><b>'+esc(p.name)+'</b><small class="pos-muted">'+esc(p.generic_name||p.sku||"")+'</small></td><td>'+item.quantity+' '+esc(p.unit||"unidade")+'</td><td>'+money(p.sale_price)+'</td><td>'+money(p.sale_price*item.quantity)+'</td><td><button class="mini-btn" data-remove-cart="'+p.id+'">Remover</button></td></tr>':'';
    }).join('');
    const total=state.cart.reduce((n,item)=>{const p=products.find(x=>x.id===item.product_id);return n+(p?Number(p.sale_price)*item.quantity:0);},0);
    const last=state.lastSale;
    return head("Ponto de venda (POS)","Pesquisa por nome, princípio activo, SKU ou EAN. A venda e a baixa FEFO são confirmadas no PostgreSQL.")+
      '<section class="panel pos-panel"><div class="panel-head"><div><h3>Adicionar produto</h3><span class="panel-sub">O leitor de código de barras funciona como teclado: leia o código e prima Enter.</span></div></div>'+
      '<div class="form-grid pos-form-grid">'+
      '<div class="field full"><label for="posSearch">Pesquisar / ler código de barras (EAN)</label><input id="posSearch" type="search" autocomplete="off" placeholder="Nome, princípio activo, SKU ou código de barras…"><div id="posSearchResults" class="pos-search-results" aria-live="polite"></div></div>'+
      '<div class="field"><label for="posProduct">Medicamento / produto</label><select id="posProduct"><option value="">Seleccione um produto</option>'+products.map(p=>'<option value="'+p.id+'">'+esc(p.name)+' · '+esc(p.barcode||p.sku||"Sem código")+' · '+money(p.sale_price)+'</option>').join('')+'</select></div>'+
      '<div class="field"><label for="posQuantity">Quantidade ('+esc("unidade")+' / '+esc("unid. cadastrada") +')</label><input id="posQuantity" type="number" min="0.001" step="0.001" value="1"></div>'+
      '<div class="field"><label for="posPayment">Pagamento</label><select id="posPayment"><option value="cash">Numerário</option><option value="card">Cartão</option><option value="transfer">Transferência</option><option value="multicaixa_express">Multicaixa Express</option><option value="other">Outro</option></select></div>'+
      '<div class="field"><label for="posCustomer">Cliente</label><select id="posCustomer"><option value="">Venda sem cliente identificado</option>'+customers.map(c=>'<option value="'+c.id+'">'+esc(c.full_name)+'</option>').join('')+'</select></div>'+
      '<div class="field"><label for="posPrescription">Receita médica</label><select id="posPrescription"><option value="">Sem receita associada</option>'+prescriptions.map(r=>'<option value="'+r.id+'">'+esc(r.prescription_number)+' · '+esc(r.patient_name)+' · '+esc(r.prescriber_name||"Prescritor não indicado")+'</option>').join('')+'</select></div>'+
      '<div class="field"><label for="posDiscount">Desconto (Kz)</label><input id="posDiscount" type="number" min="0" step="0.01" value="0"></div>'+
      '<div class="field"><label for="posTax">Imposto informado (Kz)</label><input id="posTax" type="number" min="0" step="0.01" value="0"><small>Não representa cálculo fiscal automático nem factura fiscal.</small></div>'+
      '<div class="field full" id="posProductInfo"><div class="pos-product-info">Seleccione um produto para consultar a ficha disponível.</div></div>'+
      '<div class="field full"><button class="btn btn-light" id="posAdd" type="button">＋ Adicionar ao carrinho</button></div></div></section>'+
      '<section class="panel"><div class="panel-head"><h3>Carrinho</h3><span class="panel-sub">'+state.cart.length+' linha(s)</span></div><div class="table-wrap"><table><thead><tr><th>Produto</th><th>Qtd.</th><th>Preço unit.</th><th>Total</th><th></th></tr></thead><tbody>'+ (rows||'<tr><td colspan="5" class="empty">Carrinho vazio.</td></tr>')+'</tbody></table></div><div class="page-head pos-checkout"><div><h2>Total estimado: '+money(total)+'</h2><p>O total definitivo será recalculado no PostgreSQL.</p></div><button class="btn btn-primary" id="posCheckout" '+(!state.cart.length?'disabled':'')+'>Finalizar venda</button></div></section>'+
      (last?'<section class="panel pos-last-sale"><div><b>Última venda concluída: '+esc(last.sale_number)+'</b><p>'+money(last.total)+' · Talão de venda (não fiscal)</p></div><button class="btn btn-light" id="printPosReceipt" type="button">Imprimir talão térmico</button></section>':'');
  }
  function updatePosProductInfo(){
    const id=$("#posProduct")?.value, p=(state.data.products||[]).find(x=>x.id===id), target=$("#posProductInfo");
    if(!target)return;
    const quantityLabel=document.querySelector('label[for="posQuantity"]');
    if(quantityLabel)quantityLabel.textContent="Quantidade ("+(p?.unit||"unidade")+")";
    if(!p){target.innerHTML='<div class="pos-product-info">Seleccione um produto para consultar a ficha disponível.</div>';return;}
    target.innerHTML='<div class="pos-product-info"><b>'+esc(p.name)+'</b><div class="pos-product-facts"><span>Princípio activo: '+esc(p.generic_name||"Não indicado")+'</span><span>Categoria: '+esc(p.category||"—")+'</span><span>Unidade: '+esc(p.unit||"unidade")+'</span><span>EAN / SKU: '+esc(p.barcode||p.sku||"—")+'</span><span>Stock disponível: '+availableStock(p.id)+'</span><span>Receita obrigatória: '+(p.requires_prescription?"Sim":"Não")+'</span></div></div>';
  }
  function printPosReceipt(){
    const sale=state.lastSale;if(!sale)return;
    const w=window.open("","_blank","width=420,height=720");
    if(!w){toast("Permita a abertura da janela para imprimir o talão.");return;}
    const itemRows=sale.items.map(i=>'<tr><td>'+esc(i.name)+'</td><td>'+i.quantity+'</td><td>'+money(i.unit_price*i.quantity)+'</td></tr>').join("");
    w.document.write('<!doctype html><html lang="pt"><head><meta charset="utf-8"><title>Talão '+esc(sale.sale_number)+'</title><style>@page{size:80mm auto;margin:4mm}*{box-sizing:border-box}body{font:12px/1.4 Arial,sans-serif;color:#111;width:72mm;margin:0 auto}h2,p{margin:4px 0;text-align:center}.center{text-align:center}.line{border-top:1px dashed #555;margin:8px 0}table{width:100%;border-collapse:collapse}td{padding:4px 0;vertical-align:top}td:last-child{text-align:right}.total{font-size:16px;font-weight:bold;text-align:right;margin-top:8px}.small{font-size:10px}.no-fiscal{font-weight:bold;text-align:center;margin-top:12px}</style></head><body><h2>'+esc(state.profile?.name||"Farmácia")+'</h2><p class="small">'+esc(state.profile?.nif||"")+'</p><div class="line"></div><p>Venda: '+esc(sale.sale_number)+'</p><p>'+esc(new Date(sale.created_at).toLocaleString("pt-AO"))+'</p><p>Cliente: '+esc(sale.customer_name||"Consumidor final")+'</p>'+(sale.prescription_number?'<p>Receita: '+esc(sale.prescription_number)+'</p><p>Prescritor: '+esc(sale.prescriber_name||"Não indicado")+'</p>':'')+'<div class="line"></div><table>'+itemRows+'</table><div class="line"></div><p>Subtotal: '+money(sale.subtotal)+'</p><p>Desconto: '+money(sale.discount)+'</p><p>Imposto informado: '+money(sale.tax)+'</p><div class="total">TOTAL: '+money(sale.total)+'</div><p>Pagamento: '+esc(sale.payment_method)+'</p><div class="no-fiscal">TALÃO DE VENDA — NÃO É FACTURA FISCAL</div><p class="center small">KANAWA SOFT · FARMÁCIA PRO</p><script>window.onload=()=>window.print();<\/script></body></html>');
    w.document.close();
  }
  async function addPosItem(){
    const id=$("#posProduct").value,qty=Number($("#posQuantity").value);
    const p=(state.data.products||[]).find(x=>x.id===id);
    if(!p||!Number.isFinite(qty)||qty<=0){toast("Seleccione um produto e uma quantidade válida.");return;}
    if(availableStock(id)<qty){toast("Stock disponível insuficiente ou lote expirado.");return;}
    const existing=state.cart.find(x=>x.product_id===id);
    if(existing)existing.quantity+=qty;else state.cart.push({product_id:id,quantity:qty});
    render();
  }
  async function checkoutPos(){
    if(!state.cart.length)return;
    const selectedCustomer=$("#posCustomer")?.value||null;
    const selectedPrescription=$("#posPrescription")?.value||null;
    const selectedPrescriptionRow=(state.data.prescriptions||[]).find(r=>r.id===selectedPrescription);
    if(selectedPrescriptionRow?.customer_id&&selectedCustomer&&selectedPrescriptionRow.customer_id!==selectedCustomer){toast("A receita seleccionada pertence a outro cliente.");return;}
    const payload={p_pharmacy_id:pharmacyId,p_items:state.cart.map(item=>({product_id:item.product_id,quantity:Number(item.quantity)})),
      p_payment_method:$("#posPayment").value,p_discount:Number($("#posDiscount").value||0),
      p_tax:Number($("#posTax").value||0),p_customer_id:selectedCustomer,p_prescription_id:selectedPrescription};
    const button=$("#posCheckout");if(button)button.disabled=true;
    try{
      const receiptItems=state.cart.map(item=>{
        const p=(state.data.products||[]).find(x=>x.id===item.product_id);
        return {name:p?.name||"Produto",quantity:item.quantity,unit_price:Number(p?.sale_price||0)};
      });
      const customerName=(state.data.customers||[]).find(c=>c.id===selectedCustomer)?.full_name||"";
      const prescription=selectedPrescriptionRow;
      const {data,error}=await sb.rpc("complete_pharmacy_sale",payload);
      if(error)throw error;
      state.lastSale={...data,items:receiptItems,customer_name:customerName,prescription_number:prescription?.prescription_number||"",prescriber_name:prescription?.prescriber_name||"",payment_method:payload.p_payment_method,created_at:new Date().toISOString()};
      state.cart=[];
      await refresh();
      toast("Venda "+data.sale_number+" concluída. Total: "+money(data.total));
    }catch(err){toast(err.message||"Não foi possível concluir a venda.");if(button)button.disabled=false;}
  }
  function purchasePage(){
    const products=(state.data.products||[]).filter(p=>p.active);
    const suppliers=state.data.suppliers||[];
    const rows=state.purchaseCart.map((x,i)=>{const p=products.find(p=>p.id===x.product_id);return '<tr><td>'+esc(p?.name||'Produto')+'</td><td>'+x.quantity+'</td><td>'+esc(x.lot_number)+'</td><td>'+money(x.unit_cost)+'</td><td>'+money(x.quantity*x.unit_cost)+'</td><td><button class="mini-btn" data-remove-purchase="'+i+'">Remover</button></td></tr>';}).join('');
    const total=state.purchaseCart.reduce((n,x)=>n+x.quantity*x.unit_cost,0);
    return head("Recepção de compras","Registe a factura, fornecedor, quantidades e lotes. A recepção actualiza o stock numa única transacção.")+
      '<section class="panel"><div class="form-grid"><div class="field"><label>Fornecedor</label><select id="purchaseSupplier"><option value="">Sem fornecedor associado</option>'+suppliers.map(s=>'<option value="'+s.id+'">'+esc(s.name)+'</option>').join('')+'</select></div><div class="field"><label>N.º da factura do fornecedor</label><input id="purchaseInvoice" placeholder="Referência da factura"></div><div class="field"><label>Produto</label><select id="purchaseProduct"><option value="">Seleccione</option>'+products.map(p=>'<option value="'+p.id+'">'+esc(p.name)+'</option>').join('')+'</select></div><div class="field"><label>Quantidade recebida</label><input id="purchaseQuantity" type="number" min="0.001" step="0.001" value="1"></div><div class="field"><label>Custo unitário (Kz)</label><input id="purchaseCost" type="number" min="0" step="0.01" value="0"></div><div class="field"><label>Número do lote</label><input id="purchaseLot" required></div><div class="field"><label>Validade</label><input id="purchaseExpiry" type="date"></div><div class="field"><label>Imposto (Kz)</label><input id="purchaseTax" type="number" min="0" step="0.01" value="0"></div><div class="field full"><button class="btn btn-light" id="purchaseAdd">Adicionar linha</button></div></div></section>'+
      '<section class="panel"><div class="panel-head"><h3>Itens a receber</h3><span class="panel-sub">'+state.purchaseCart.length+' linha(s)</span></div><div class="table-wrap"><table><thead><tr><th>Produto</th><th>Qtd.</th><th>Lote</th><th>Custo unit.</th><th>Total</th><th></th></tr></thead><tbody>'+(rows||'<tr><td colspan="6" class="empty">Nenhum item adicionado.</td></tr>')+'</tbody></table></div><div class="page-head"><div><h2>Total estimado: '+money(total+Number($("#purchaseTax")?.value||0))+'</h2><p>O servidor valida os produtos e cria os lotes e movimentos de stock.</p></div><button class="btn btn-primary" id="purchaseReceive" '+(!state.purchaseCart.length?'disabled':'')+'>Confirmar recepção</button></div></section>';
  }
  function addPurchaseItem(){
    const productId=$("#purchaseProduct").value,quantity=Number($("#purchaseQuantity").value),unit_cost=Number($("#purchaseCost").value);
    const lot_number=$("#purchaseLot").value.trim(),expiry_date=$("#purchaseExpiry").value||null;
    if(!productId||!Number.isFinite(quantity)||quantity<=0||!Number.isFinite(unit_cost)||unit_cost<0||!lot_number){toast("Preencha produto, quantidade, custo e número do lote.");return;}
    if(expiry_date&&expiry_date<new Date().toISOString().slice(0,10)){toast("A validade não pode estar no passado.");return;}
    state.purchaseCart.push({product_id:productId,quantity,unit_cost,lot_number,expiry_date});
    render();
  }
  async function receivePurchase(){
    if(!state.purchaseCart.length)return;
    const button=$("#purchaseReceive");if(button)button.disabled=true;
    try{
      const {data,error}=await sb.rpc("receive_pharmacy_purchase",{
        p_pharmacy_id:pharmacyId,p_supplier_id:$("#purchaseSupplier").value||null,
        p_items:state.purchaseCart,p_tax:Number($("#purchaseTax").value||0),
        p_invoice_number:$("#purchaseInvoice").value.trim()||null,p_notes:null
      });
      if(error)throw error;
      state.purchaseCart=[];await refresh();
      toast("Compra "+data.purchase_number+" recebida. Total: "+money(data.total));
    }catch(err){toast(err.message||"Não foi possível receber a compra.");if(button)button.disabled=false;}
  }
  function cashPage(){
    const sessions=state.data.cash_sessions||[];
    const open=sessions.find(s=>s.status==="open");
    const movements=(state.data.cash_movements||[]).filter(m=>!open||m.session_id===open.id);
    const total=movements.reduce((n,m)=>n+(["opening","sale","income"].includes(m.movement_type)?Number(m.amount):["expense","refund"].includes(m.movement_type)?-Number(m.amount):0),0);
    return head("Caixa e turnos","Abertura, movimentos, conferência e fecho do caixa.")+
      '<section class="panel"><div class="panel-head"><h3>'+ (open?'Turno actualmente aberto':'Nenhum turno aberto')+'</h3><span class="panel-sub">'+(open?'Aberto em '+date(open.opened_at):'Pode iniciar um novo turno')+'</span></div>'+
      (open?'<p>Fundo inicial: <b>'+money(open.opening_amount)+'</b></p><p>Saldo esperado calculado: <b>'+money(total)+'</b></p><button class="btn btn-primary" id="closeCashShift">Fechar turno</button>':'<button class="btn btn-primary" id="openCashShift">Abrir turno de caixa</button>')+
      '</section><section class="panel"><div class="panel-head"><h3>Histórico de turnos</h3></div><div class="table-wrap"><table><thead><tr><th>Estado</th><th>Abertura</th><th>Fecho</th><th>Valor inicial</th><th>Valor contado</th></tr></thead><tbody>'+
      (sessions.map(s=>'<tr><td>'+esc(s.status)+'</td><td>'+date(s.opened_at)+'</td><td>'+date(s.closed_at)+'</td><td>'+money(s.opening_amount)+'</td><td>'+money(s.closing_amount)+'</td></tr>').join('')||'<tr><td colspan="5" class="empty">Sem turnos registados.</td></tr>')+
      '</tbody></table></div></section>';
  }
  async function openCashShift(){
    const amount=Number(prompt("Fundo inicial de caixa (Kz):","0"));
    if(!Number.isFinite(amount)||amount<0)return;
    try{const {error}=await sb.rpc("open_pharmacy_cash",{p_pharmacy_id:pharmacyId,p_opening_amount:amount});if(error)throw error;await refresh();toast("Turno de caixa aberto.");}
    catch(e){toast(e.message||"Não foi possível abrir o caixa.");}
  }
  async function closeCashShift(){
    const session=(state.data.cash_sessions||[]).find(s=>s.status==="open");if(!session)return;
    const amount=Number(prompt("Introduza o valor contado fisicamente (Kz):","0"));
    if(!Number.isFinite(amount)||amount<0)return;
    try{const {data,error}=await sb.rpc("close_pharmacy_cash",{p_pharmacy_id:pharmacyId,p_session_id:session.id,p_counted_amount:amount});if(error)throw error;await refresh();toast("Caixa fechado. Diferença: "+money(data.variance));}
    catch(e){toast(e.message||"Não foi possível fechar o caixa.");}
  }
  function special(id){
    if(id==="reports"){const sales=state.data.sales||[],fin=state.data.finance_entries||[];return head("Relatórios","Indicadores financeiros e operacionais.")+`<div class="report-grid"><div class="report-box"><h3>Vendas</h3><p>${sales.length} venda(s)<br><b>${money(sales.reduce((n,x)=>n+Number(x.total||0),0))}</b></p></div><div class="report-box"><h3>Finanças</h3><p>${fin.length} lançamento(s)<br>Receitas: ${money(fin.filter(x=>x.entry_type==="income").reduce((n,x)=>n+Number(x.amount),0))}<br>Despesas: ${money(fin.filter(x=>x.entry_type==="expense").reduce((n,x)=>n+Number(x.amount),0))}</p></div><div class="report-box"><h3>Inventário</h3><p>${(state.data.products||[]).length} produtos<br>${(state.data.product_batches||[]).length} lotes</p></div></div><p><button class="btn btn-light" id="printReport">Imprimir</button></p>`;}
    if(id==="settings"){const p=state.profile||{};return head("Configurações","Dados de identificação e localização da farmácia.")+`<section class="panel"><form id="settingsForm" class="form-grid"><div class="field"><label>Nome da farmácia</label><input name="name" required value="${esc(p.name)}"></div><div class="field"><label>NIF</label><input name="nif" value="${esc(p.nif)}"></div><div class="field"><label>País (ISO)</label><input name="country_code" maxlength="2" value="${esc(p.country_code)}"></div><div class="field"><label>Moeda (ISO)</label><input name="currency_code" maxlength="3" value="${esc(p.currency_code)}"></div><div class="field"><label>Fuso horário</label><input name="timezone" value="${esc(p.timezone)}"></div><div class="field full"><button class="btn btn-primary">Guardar dados</button></div></form></section>`;}
    if(id==="users"){const members=state.data.pharmacy_members||[];return head("Utilizadores e perfis","Membros associados a esta farmácia. Convites e contas Auth devem ser criados por fluxo seguro de administração.")+`<div class="table-card"><div class="table-wrap"><table><thead><tr><th>Utilizador ID</th><th>Função</th><th>Estado</th><th>Desde</th></tr></thead><tbody>${members.map(m=>`<tr><td>${esc(m.user_id)}</td><td>${esc(m.role)}</td><td>${esc(m.status)}</td><td>${date(m.created_at)}</td></tr>`).join("")||"<tr><td colspan='4' class='empty'>Sem membros.</td></tr>"}</tbody></table></div></div>`;}
    if(id==="cash"){const sessions=state.data.cash_sessions||[],mov=state.data.cash_movements||[];return head("Caixa e turnos","Sessões de caixa e movimentos registados.")+`<div class="stats-grid">${stat("Sessões",sessions.length,"Turnos")}${stat("Abertas",sessions.filter(x=>x.status==="open").length,"Em curso")}${stat("Movimentos",mov.length,"Histórico")}</div><div class="table-card"><div class="table-wrap"><table><thead><tr><th>Abertura</th><th>Valor inicial</th><th>Estado</th></tr></thead><tbody>${sessions.map(x=>`<tr><td>${date(x.opened_at)}</td><td>${money(x.opening_amount)}</td><td>${esc(x.status)}</td></tr>`).join("")||"<tr><td colspan='3' class='empty'>Sem sessões de caixa.</td></tr>"}</tbody></table></div></div><button class="btn btn-primary" id="openCash">＋ Abrir turno</button>`;}
    if(id==="audit"){const rows=state.data.audit_logs||[];return head("Auditoria e actividade","Registos de actividade guardados no servidor.")+`<div class="table-card"><div class="table-wrap"><table><thead><tr><th>Data</th><th>Acção</th><th>Entidade</th><th>Detalhes</th></tr></thead><tbody>${rows.map(x=>`<tr><td>${date(x.created_at)}</td><td>${esc(x.action)}</td><td>${esc(x.entity_type)}</td><td>${esc(JSON.stringify(x.details))}</td></tr>`).join("")||"<tr><td colspan='4' class='empty'>Sem eventos.</td></tr>"}</tbody></table></div></div>`;}
    return head("Módulo","Disponível.");
  }
  function render(){
    const label=modules.find(x=>x[0]===state.page)?.[2]||"Painel";
    $("#pageTitle").textContent=label;
    document.querySelectorAll(".nav-item").forEach(b=>b.classList.toggle("active",b.dataset.page===state.page));
    $("#content").innerHTML=state.page==="dashboard"?dashboard():state.page==="sales"?posPage():state.page==="purchases"?purchasePage():state.page==="cash"?cashPage():cfg[state.page]?tablePage(state.page):special(state.page);
    $("#content").querySelectorAll("[data-go]").forEach(b=>b.onclick=()=>go(b.dataset.go));
    const add=$("#addRecord");if(add)add.onclick=()=>openForm(state.page);
    const search=$("#tableSearch");if(search)search.oninput=()=>{const term=search.value.toLowerCase();const c=cfg[state.page];const rows=getRows(state.page).filter(r=>Object.values(r).join(" ").toLowerCase().includes(term));$("#tableBody").innerHTML=rows.map(r=>`<tr>${c.cols.map(([k])=>`<td>${fmtCell(k,r[k])}</td>`).join("")}</tr>`).join("")||`<tr><td colspan="${c.cols.length}" class="empty">Sem resultados.</td></tr>`;};
    const posSearch=$("#posSearch");
    if(posSearch)posSearch.oninput=()=>{
      const term=posSearch.value.trim().toLocaleLowerCase("pt-AO");
      const matches=(state.data.products||[]).filter(p=>p.active&&[p.name,p.generic_name,p.sku,p.barcode].some(v=>String(v||"").toLocaleLowerCase("pt-AO").includes(term))).slice(0,8);
      const box=$("#posSearchResults");
      if(box)box.innerHTML=term?matches.map(p=>'<button type="button" class="pos-result" data-pos-pick="'+p.id+'"><b>'+esc(p.name)+'</b><small>'+esc(p.generic_name||"")+' · '+esc(p.barcode||p.sku||"")+'</small></button>').join("")||'<div class="pos-no-results">Nenhum produto encontrado.</div>':"";
    };
    if(posSearch)posSearch.onkeydown=e=>{
      if(e.key!=="Enter")return;
      e.preventDefault();
      const term=posSearch.value.trim().toLocaleLowerCase("pt-AO");
      const all=(state.data.products||[]).filter(p=>p.active);
      const exact=all.find(p=>[p.barcode,p.sku].some(v=>String(v||"").toLocaleLowerCase("pt-AO")===term));
      const nameMatches=all.filter(p=>[p.name,p.generic_name].some(v=>String(v||"").toLocaleLowerCase("pt-AO").includes(term)));
      const match=exact||(nameMatches.length===1?nameMatches[0]:null);
      if(!match){toast(nameMatches.length>1?"Existem vários produtos semelhantes. Seleccione um resultado.":"Código ou produto não encontrado.");return;}
      $("#posProduct").value=match.id;updatePosProductInfo();addPosItem();posSearch.value="";$("#posSearchResults").innerHTML="";
    };
    $("#posSearchResults")?.querySelectorAll("[data-pos-pick]").forEach(b=>b.onclick=()=>{$("#posProduct").value=b.dataset.posPick;updatePosProductInfo();$("#posSearch").value="";$("#posSearchResults").innerHTML="";});
    if($("#posProduct"))$("#posProduct").onchange=updatePosProductInfo;
    if($("#posAdd"))$("#posAdd").onclick=addPosItem;
    if($("#printPosReceipt"))$("#printPosReceipt").onclick=printPosReceipt;
    if($("#purchaseAdd"))$("#purchaseAdd").onclick=addPurchaseItem;
    if($("#purchaseReceive"))$("#purchaseReceive").onclick=receivePurchase;
    if($("#openCashShift"))$("#openCashShift").onclick=openCashShift;
    if($("#closeCashShift"))$("#closeCashShift").onclick=closeCashShift;
    document.querySelectorAll("[data-remove-purchase]").forEach(b=>b.onclick=()=>{state.purchaseCart.splice(Number(b.dataset.removePurchase),1);render();});
    if($("#posCheckout"))$("#posCheckout").onclick=checkoutPos;
    document.querySelectorAll("[data-remove-cart]").forEach(b=>b.onclick=()=>{state.cart=state.cart.filter(x=>x.product_id!==b.dataset.removeCart);render();});
    if($("#printReport"))$("#printReport").onclick=()=>window.print();
    if($("#openCash"))$("#openCash").onclick=openCash;
    if($("#settingsForm"))$("#settingsForm").onsubmit=saveSettings;
  }
  function go(id){if(!canAccess(id)){toast("A sua função não tem permissão para abrir este módulo.");return;}state.page=id;$("#sidebar").classList.remove("open");render();window.scrollTo({top:0,behavior:"smooth"});}
  function openForm(id){
    const c=cfg[id];if(!c||!canCreate(id)){toast("A sua função não tem permissão para criar este registo.");return;}
    $("#dialogEyebrow").textContent=c.title.toUpperCase();$("#dialogTitle").textContent="Novo registo";
    $("#formFields").innerHTML=c.fields.map(([k,l,t,req,opts])=>{let field=t==="select"?`<select name="${k}" ${req?"required":""}>${opts.map(o=>`<option value="${esc(o)}">${esc(o)}</option>`).join("")}</select>`:t==="textarea"?`<textarea name="${k}" rows="3"></textarea>`:t==="checkbox"?`<input name="${k}" type="checkbox" value="true">`:`<input name="${k}" type="${t}" ${req?"required":""} ${t==="number"?'min="0" step="any"':""}>`;return `<div class="field ${t==="textarea"?"full":""}"><label>${l}${req?" *":""}</label>${field}</div>`;}).join("");
    $("#recordDialog").showModal();
    $("#recordForm").onsubmit=async e=>{e.preventDefault();const fd=new FormData(e.currentTarget),payload={pharmacy_id:pharmacyId};for(const [k,v] of fd.entries())payload[k]=v;
      c.fields.forEach(([k,,t])=>{if(t==="number"&&payload[k]!==undefined)payload[k]=Number(payload[k]);if(t==="checkbox")payload[k]=fd.has(k);});
      try{const {data:{user}}=await sb.auth.getUser();const {error}=await sb.from(c.table).insert(payload);if(error)throw error;
        await sb.from("audit_logs").insert({pharmacy_id:pharmacyId,actor_id:user.id,action:"create",entity_type:c.table,details:{fields:Object.keys(payload).filter(k=>k!=="pharmacy_id")}});
        $("#recordDialog").close();await refresh();toast("Registo gravado na base de dados.");}catch(err){toast(err.message||"Não foi possível gravar.");}
    };
  }
  async function openCash(){await openCashShift();}
  async function saveSettings(e){e.preventDefault();const payload=Object.fromEntries(new FormData(e.currentTarget).entries());payload.country_code=payload.country_code.toUpperCase();payload.currency_code=payload.currency_code.toUpperCase();try{const {error}=await sb.from("pharmacies").update(payload).eq("id",pharmacyId);if(error)throw error;await refresh();toast("Dados da farmácia actualizados.");}catch(err){toast(err.message);}}
  async function refresh(){try{await load();render();}catch(e){console.error("[KANAWA DATA]",e);$("#content").innerHTML=head("Erro ao carregar dados","A ligação existe, mas a consulta foi recusada ou falhou.")+`<div class="notice">${esc(e.message||"Erro desconhecido")}</div><button class="btn btn-primary" id="retryLoad">Tentar novamente</button>`;$("#retryLoad").onclick=refresh;}}
  $("#navigation").innerHTML=modules.filter(([id])=>canAccess(id)).map(([id,icon,label])=>`<button class="nav-item" data-page="${id}"><span class="nav-icon">${icon}</span>${label}</button>`).join("");
  $("#navigation").onclick=e=>{const b=e.target.closest("[data-page]");if(b)go(b.dataset.page);};
  $("#menuToggle").onclick=()=>$("#sidebar").classList.toggle("open");
  $("#userButton").onclick=async()=>{if(confirm("Terminar sessão?")){await sb.auth.signOut();location.reload();}};
  $("#closeDialog").onclick=()=>$("#recordDialog").close();$("#cancelDialog").onclick=()=>$("#recordDialog").close();
  $("#today").textContent=new Date().toLocaleDateString("pt-AO",{day:"2-digit",month:"short",year:"numeric"});$("#year").textContent=new Date().getFullYear();
  const brand=$(".brand");if(brand){brand.querySelector("small").textContent=pharmacy.name||"FARMÁCIA";brand.querySelector("strong").textContent="KANAWA SOFT";}
  const userButton=$("#userButton");if(userButton){userButton.querySelector("b").textContent=pharmacy.name||"Farmácia";userButton.querySelector("small").textContent=role.replaceAll("_"," ");}
  const footer=$(".sidebar-footer");if(footer)footer.innerHTML='<span class="status-dot"></span> Ligação segura<small>Dados sincronizados</small>';
  refresh();
})();