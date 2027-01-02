# Histórico
## 0.13.2 — Automação e armazenamento (proposto)
- Sugestões offline de cidades enquanto digita, pré-preenchimento por evento da Google Agenda e localização aproximada sob demanda.
- Arte oficial na tela inicial; diagnóstico de arquivos internos, fotos, documentos e cache, sem apagar dados automaticamente.

## 0.13.1 — Refinamento UI/UX (proposto)
- Central individual, cartões compactos, ajustes agrupados, galeria e redução de controles repetidos.

## 0.13.0 — Batch 13 (candidato)
- Falha de capa isolada por viagem, preservação da referência e reparo explícito.
- Lista de viagens construída sob demanda, atualização de widget sem perder invalidações, tela de recuperação rolável.
- Gate nativo e contrato de privacidade Android obrigatórios antes do release. Auditoria e checklist de lançamento.

## 0.12.0 — Batch 12 (proposto)
- Passaporte com carimbos de visitas explicitamente confirmadas, conquistas, mapa de cidades e retrospectiva por ano.
- Widget Android opcional com total de carimbos e acesso ao passaporte.
- Mapa de territórios offline por carimbos confirmados, incluindo regiões quando cobertas pelo atlas; coordenadas de cidade opcionais.
- Inclusão opcional de carimbos no backup local criptografado, importação v1 compatível e restauração transacional como novas viagens.

## 0.11.0 — Batch 11 (proposto)
- Conta Miau opcional por adaptador SDK e retorno OAuth existente; cancelamento explícito e visitante.
- Backup portátil seletivo cifrado por senha, restauração transacional como cópias e deduplicação de conteúdo.
- Sincronização bidirecional de atividades vinculadas à agenda Google selecionada, com conflitos explícitos, retomada e editor manual opcional.
- Contrato portátil entre Miau Apps, com prévia e dados mínimos; receptores e envio direto dependem de validação separada.
- Backup S3 cifrado e isolado, com quotas e retenção; flag desativada até validação de produção.
- Minutas legais e componente de aceite versionado, ainda em revisão.

## 0.10.x — Push de colaboração
- FCM para avisos genéricos de alterações compartilhadas, com autorização por sessão, registro opcional de dispositivo e sincronização periódica como reserva.
- Correção da rota autorizada de colaboração da Conta Miau no gateway.

## 0.10.0 — Batch 10 (proposto)
- Espaços compartilhados opcionais, convites com expiração, papéis, fila local e conflitos por item.
- Vínculos explícitos e atualização bidirecional de roteiro, orçamento e bagagem; protege campos pessoais e conflitos.
- Fila e cache individualmente cifrados; reabertura offline read-only da última participação confirmada por até 7 dias.
- Sincronização automática opcional em segundo plano e notificações genéricas; backend isolado no Supabase existente, validado em PostgreSQL descartável.

## 0.9.0 — Batch 9 (proposto)
- Diário local por viagem: relatos, fotos em resolução de até 3.000 px, avaliações, favoritos, filtros e retrospectivas reais.
- Rascunhos recuperáveis; criptografia individual de relatos, fotos, miniaturas e rascunhos (SQLite v12), com chave protegida no Android.
- Exportação local de álbum completo e retrospectiva em PDF, com ação explícita para salvar ou compartilhar.

## 0.8.0 — Batch 8 (proposto)
- Modo viagem com agenda local por fuso, próxima atividade, acesso protegido a reservas/documentos, bagagem e despesas recentes.
- Lembretes locais Android vinculáveis a compromissos do roteiro, reservas e validade de documentos; reagendamento quando a fonte muda, recuperação persistente e opção de alarmes mais pontuais com acesso explícito do Android.
- Previsão Open-Meteo por destino selecionado e cache de uma hora.

## 0.7.0 — Batch 7 (proposto)
- Explorar com lugares favoritos, destinos desejados, visitados, pesquisa explícita de endereços e cadastro manual.
- MapLibre Native/OpenFreeMap, vínculos com viagens e atividades, distância em linha reta e navegação externa, cache local.

## 0.6.0 — Batch 6 (proposto)
- Bagagem e checklist por viajante, quantidades guardadas, peso unitário, tara e franquia informada.
- Sugestões locais por duração, tipo e clima informado; modelos reutilizáveis, seleção editável e importação sem duplicatas.
- Malas individuais com identidade, nome, tara, limite e checklist próprios; rascunhos recuperáveis após reabrir o app.

## 0.5.0 — Batch 5 (proposto)
- Reservas, documentos, códigos, contatos e validades em cofre local autenticado pelo Android.
- Anexos PDF/JPEG/PNG selecionados pelo usuário, visualização offline e limites individuais/acumulados; sem compartilhamento automático.

## 0.4.0 — Batch 4 (proposto)
- Orçamento geral e por categoria, despesas previstas/realizadas, pagamentos e parcelas por moeda.
- Metas de economia, cotas ponderadas, saldos e reembolsos, armazenados localmente.
- Cotações BCE/manual com snapshot histórico, pagamentos parciais, recuperação de rascunhos e importação local de extratos OFX/CSV.

## 0.3.0 — Batch 3 (proposto)
- Roteiros offline por dia, calendário mensal, atividades, horários locais, duração, endereços e observações.
- Conflitos de horário, reorganização por arrastar ou botões, migração SQLite v3 sem apagar viagens ou rascunhos.

## 0.2.0 — Batch 2 (proposto, não publicado)
- Cadastro e gerenciamento offline de viagens, seis status, datas, destinos, acompanhantes e capas locais.
- Próxima aventura e contagem regressiva calculadas a partir dos registros reais.
- Migração SQLite v1→v2 preservando preferências.

## 0.1.6 — Batch 1
- Welcome visitante, identidade inicial, navegação e temas persistentes.
- Fundação local SQLite/Drift e documentação de critérios de aceite.
- Ícone oficial Astra, cinco glifos originais Phosphor compatíveis com Flutter 3.50 e lockfile versionado.
- Pipeline Android com assinatura permanente, feed version.json estático, filtro documental e atualizador interno com validação de pacote, hash e certificado.
