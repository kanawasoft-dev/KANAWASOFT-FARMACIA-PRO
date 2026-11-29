# Estado técnico — KANAWA SOFT FARMÁCIA PRO

## Implementado no repositório
- Login distingue a Central SaaS (`platform_admins`) e a área de uma farmácia (`pharmacy_members`).
- O painel operacional consulta o Supabase por `pharmacy_id`; o isolamento final depende das políticas RLS do PostgreSQL.
- Módulos existentes: produtos, fornecedores, clientes, lotes, movimentos de stock, compras, vendas/POS, receitas, caixa, finanças, funcionários, utilizadores/membros, relatórios, configurações e auditoria.
- A migração `006_complete_pos_atomic_sales_and_stock.sql` contém a RPC `complete_pharmacy_sale`: valida tenant e permissões, calcula preços no servidor, baixa lotes por FEFO, impede venda de lotes expirados, valida receita e regista itens, stock, caixa (numerário) e auditoria numa transacção.
- A migração `007_purchase_receiving_and_cash_shift_controls.sql` contém recepção transaccional de compras e operações de abertura/fecho de caixa.
- O frontend POS foi melhorado em `frontend/app.js` e `frontend/styles.css`: pesquisa por nome/princípio activo/SKU/EAN, suporte a leitor tipo teclado, selecção de cliente e receita, ficha baseada nos campos já existentes e impressão de talão térmico não fiscal.
- As permissões de interface por função complementam, mas não substituem, RLS e validações nas RPCs.

## Limitações e próximos passos
- A conversão automática caixa/blister/unidade ainda não está implementada: o esquema actual não contém factores de conversão ou quantidades por embalagem. Não calcular conversões por suposição.
- A ficha de produto só pode mostrar os dados actualmente existentes (`generic_name`, categoria, unidade, código, preço, stock e exigência de receita). Posologia, contraindicações e interacções não existem no esquema actual.
- A receita actual guarda número, paciente, cliente associado, prescritor, data, observações e estado. A validação final de dispensa permanece na RPC.
- Não foram encontrados no repositório `ks_fiscal_documents`, `ks_finalize_fiscal_sale` ou outro motor fiscal. O campo de imposto actual é apenas um valor informado; não equivale a cálculo fiscal, factura certificada, série ou assinatura. Não criar um segundo motor fiscal. A estrutura real do Supabase tem de ser auditada antes de qualquer integração.
- Na última verificação registada, o projecto Supabase estava INACTIVE; não foi feita migração nem alteração de dados. A validação com a base de dados real depende da reactivação e auditoria do projecto.
- O workflow GitHub Actions foi accionado por push, mas a etapa de publicação Cloudflare Pages ficou SKIPPED porque o segredo `CLOUDFLARE_API_TOKEN` não estava configurado. Não foi feito deploy nesta execução.
- Convites e criação de utilizadores Auth precisam de um fluxo administrativo seguro; não colocar `service_role` ou `sb_secret` no navegador nem no GitHub.

## Segurança e publicação
- O cliente público usa apenas a publishable key.
- O domínio raiz `kanawasoft.shop` não deve ser alterado por este projecto.
- O domínio previsto para este sistema é `farmacia.kanawasoft.shop`.
- Não alterar DNS, executar migrações ou publicar sem autorização explícita.
