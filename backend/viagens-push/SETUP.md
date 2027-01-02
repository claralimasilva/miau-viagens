# Push de viagens compartilhadas

Firebase Android **br.com.miau.viagens** registrado no projeto Miau Apps
(`miauboxd`, plano Spark); somente os quatro identificadores públicos necessários
constam dos recursos Android. Nenhuma chave de conta de serviço entra no APK.

1. Após revisão e autorização explícita, aplicar `install.sql` uma vez no mesmo
   Supabase `gpdlrimrskohvgcanuod`. A migração adiciona três tabelas privadas,
   RPCs limitados e altera somente o predicado de rotas do cliente Viagens no
   gateway. Não muda consents, clients, sessões nem as regras de outros apps.
2. Implantar **viagens-push-notify** com `index.ts` e `handler.mjs`,
   verificação JWT ligada. Usa a chave compartilhada do projeto
   `MIAU_FIREBASE_SERVICE_ACCOUNT` já armazenada na Edge, nunca a imprime.
   O endpoint revalida a sessão via RPC autenticado, recebe ticket opaco
   e só a service role obtém tokens de atuais participantes autorizados.
3. O Firebase recebe apenas um sinal de despertar genérico, sem título,
   conteúdo, nome de participante, ID da viagem ou usuário. O app abre
   a fila/sincronização já autorizadas, usa o watermark para avisar
   somente mudanças de outros e não apresenta dados antes da validação.
4. A preferência existente de notificações liga o FCM, sem pedir permissão
   adicional ao iniciar. O token vinculado é limitado a quatro sessões
   por conta, expira em sete dias sem uso e é renovado no máximo uma
   vez ao dia (ou em rotação). Logout/opt-out desliga imediatamente
   a recepção local; desregistro remoto é best effort.
5. Mesmo com FCM, Doze, cotas de trabalhos expeditos, ausência de Play
   Services, offline e force-stop podem atrasar o aviso. Não existe
   promessa de entrega em tempo real. O JobScheduler periódico permanece.

Teste local do contrato: workflow `collaboration-contract` roda Postgres 17
descartável e Node, incluindo dados sintéticos, negação anônima, isolamento
do app, tickets de uso único e revogação. Teste físico em dois Androids:
instalar a atualização oficial mantendo assinatura, consentir participação,
ligar sincronização e avisos em ambos, aguardar cadastro de push,
editar uma viagem fictícia com o outro app fechado pelos recentes;
repetir após desativar notificações, revogar participação e trocar conta.
Forçar parada é diferente de fechar pelos recentes.

Para interromper a funcionalidade sem apagar dados, desativar o endpoint
e revogar EXECUTE dos RPCs de push por ação administrativa autorizada.
O RPC do Batch 10 deve permanecer permitido para o cliente Viagens;
não desfazer a autorização de colaboração ao desabilitar push.
