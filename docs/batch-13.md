# Batch 13 — auditoria e preparação para lançamento

Base main 5ead81bdddc8da5d116d74192fe6b38d8fe46d53, Batch 12 mesclado. Revisão de código e contratos, não certificação integral de segurança nem teste físico. SDK fixado; não altera assinatura, infraestrutura, permissões, banco ou versão de esquema. Backup S3 permanece desligado.

## Correções
- Uma capa ausente/corrompida impedia listTrips e, assim, acesso a todos os módulos dependentes. Agora cada digest é lido/validado uma vez por carga, falha de arquivo usa fallback explícito, sem remover referência; salvar texto preserva a referência até o usuário escolher nova foto/cor. Arquivo corrompido pode ser reparado com os bytes originais por escrita atômica. Backup continua estrito: se uma capa incluída está inválida, não produz backup silenciosamente incompleto; usuário pode desmarcar capas. Teste de regressão com duas viagens, corrupção, edição, backup sem capa, reparo e remoção explícita. Não modifica o comportamento de rascunho estruturalmente corrompido.
- Lista de viagens com ListView.builder e chaves estáveis por ID; mantém filtro e controller, reduz criação de widgets fora da tela. Não promete redução medida de RAM nem carregamento sob demanda de todos os bytes das capas.
- Atualização do widget não perde solicitação concorrente de refresh; tela de erro de inicialização tem rolagem; confirmação de exclusão explicita carimbos e separação de espaços compartilhados.
- Manifesto gerado bloqueia tráfego cleartext explícito; verificação automatizada de backup/transferência do SO desativados, FileProvider privado e restrito a updates/ e diary-share/, componentes de cofre/mapa/widget privados, serviço de jobs protegido, sem permissões amplas de armazenamento/localização em segundo plano, widget sem atualização periódica. Escopo: manifesto fonte gerado, não auditoria completa do manifesto final mesclado por dependências.
- Job nativo antes restrito a PR agora obrigatório também na main; release depende de Flutter, Java/JUnit e contratos de capa/colaboração/backup. Verifica manifesto novamente antes de assinar. Mantém assinatura permanente, validação do pacote/certificado/SHA-256 e feed somente após APK público verificado. Não altera segredo, tag, feed ou release anterior.

## Matriz de lançamento (revisão de implementação, não declarar QA concluído)
| Área | Evidência no repositório | Pendente para aceite físico/operacional |
|---|---|---|
| Fundação/temas | test/app_test.dart, SQLite, SDK | instalação e retomada no Moto G86/Samsung A54, claro/escuro, 320dp/2x, contraste e teclado |
| Viagens/roteiro | test/trips_test.dart, itinerary tests, regressão de capa | navegação real, rascunhos e atualização preservando banco antigo |
| Finanças | finance tests, validação e importação local | conferência de moedas, parcelas, OFX/CSV real e offline |
| Cofre | vault tests, AES-GCM/Keystore, SAF, manifesto privado | biometria/PIN, PDF/QR, bloquear ao sair e não expor conteúdo |
| Bagagem | packing tests, malas, rascunhos | pesagem, estado ao matar processo |
| Mapas/clima | MapLibre, catálogo offline, cache, atlas | download de região, offline, permissão negada, consulta real e limites |
| Modo viagem | alarmes vinculados, fuso, categorias, deep link | app fechado, reboot, Doze, permissão exata/recusada, toque frio/quente |
| Diário | armazenamento cifrado, fotos, PDF, testes | fotos grandes, zoom, rotação, compartilhamento, restauração de rascunho |
| Colaboração | RPC/RLS e CI Postgres, fila/cache cifrado, background/push | validar configuração real, dois celulares e redes, revogação, troca de conta, offline, conflito e FCM |
| Conta/agenda | OAuth existente, adapter SDK, sincronização Agenda | Google/e-mail, callback frio/quente, consentimentos, calendário escolhido, sem duplicatas e loops; verificar termos/aviso aprovados |
| Backup | portátil cifrado, restauração não destrutiva, carimbos v2, contratos S3 preparados | backup/restauração em dois aparelhos; backup de cofre e diário não incluído; S3 desligado por decisão da Clara |
| Passaporte/widget | atlas, carimbos, testes, widget padrão | pin, fronteiras cobertas pelo atlas, inclusão no backup, instalação/resize/toque; Miau Launcher não validado |
| Outros Miau Apps | sem contrato confirmado de importação | Duo, Carro, Remédios, Boxd: não simular |
| Distribuição | assinatura/pacote/hash/versionCode/feed, gate nativo reforçado | CI verde, autorização de merge, release feed novo, instalar sobre APK anterior e conferir dados, Central Miau |

## Lançamento
Ver docs/central-miau-handoff.md. Não mudar produção: busca do repositório do catálogo sem resultado acessível; Vercel retornou 403 para o projeto central-miau no escopo miau-apps, CLI não disponível. A publicação da entrada depende de acesso ao catálogo e autorização. Não declarar lançamento final sem CI verde e verificação física. Backlog avançado (Gmail/OCR/preços/IA/links públicos etc.) não foi incorporado neste batch.
