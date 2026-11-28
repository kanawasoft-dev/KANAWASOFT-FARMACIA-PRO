# Configuração de autenticação por código (OTP)

## Objectivo
A aplicação utiliza autenticação por e-mail sem palavra-passe. O utilizador pede um código de seis dígitos e confirma-o antes de entrar.

## Alteração obrigatória no Supabase Auth
Antes de publicar o frontend, abrir o projecto Supabase **KANAWASOFT-FARMACIA-PRO** e rever:

1. Authentication → Email Templates.
2. No template usado para autenticação por e-mail, incluir o token OTP com o placeholder `{{ .Token }}`. O e-mail deve apresentar o código de forma clara e informar que é de utilização única.
3. Confirmar que o envio de e-mail está configurado para entregar mensagens de autenticação.
4. Rever os limites de envio e a validade do OTP. Não desactivar protecções contra abuso.
5. Não activar criação automática de contas no login: o login da aplicação chama `signInWithOtp` com `shouldCreateUser: false`. O registo chama com `shouldCreateUser: true`.

## Fluxos implementados no frontend
- Login: e-mail → pedir código → `verifyOtp({ type: 'email' })` → validar associação e estado da farmácia → abrir painel permitido.
- Registo: e-mail → pedir código com criação de conta → confirmar código → preencher dados legais e enviar documentos.
- A recuperação por palavra-passe deixa de ser necessária, porque não existe palavra-passe no fluxo.

## Atenção antes da publicação
- Esta configuração de template ainda não foi aplicada ao projecto Supabase.
- Não executar migrações nem alterar tabelas para activar este fluxo.
- Testar primeiro com uma conta interna autorizada e confirmar: entrega do código, código expirado, reenvio, e-mail desconhecido, conta pendente, conta aprovada e sessão terminada.
- Não publicar até a configuração do template e os testes estarem concluídos.
