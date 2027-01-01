# Fotos privadas do Miau Viagens — candidato Batch 2

**Desligado até validação do ambiente real.** Clara antecipou o armazenamento privado de capas. O editor e a galeria continuam offline-first, mesmo como visitante. Somente ação explícita "Guardar capa na nuvem" com conta autenticada envia o JPEG de capa normalizado, até 1 MiB, sem localização EXIF. Nenhum original da galeria, documento, rascunho, nome da viagem ou lista de acompanhantes é enviado. Fotos originais do diário ficam para seu batch próprio.

## Contrato
- O app acessa HTTPS fixo da Conta Miau; OAuth PKCE com cliente dedicado ao Viagens, callback HTTPS /callback/miau-viagens, tokens no armazenamento seguro. Nenhuma chave AWS ou serviço entra no APK.
- PUT ?sha256=... envia JPEG recompactado e Content-Length exato. GET lista metadados privados; GET ?sha256=... recupera imagem, com hash conferido. Titular vem de JWT verificado, role authenticated, não anônimo, client_id dedicado e userinfo confirmado; nunca do parâmetro do app.
- Backend usa S3 existente somente após confirmar bucket Miau privado (não casamento), prefixo miau-viagens/covers-v1/<subject>/<digest>.jpg, HTTPS, criptografia AES256 e IAM isolado. PUT condicional sem sobrescrever; hash/verificação antes de concluir registro. Nenhuma URL pública. API faz proxy de no máximo 1 MiB.
- Ledger SQL candidato: tabela privada, RLS, RPC somente service_role, reserva atômica/idempotente; teto inicial conservador 32 MiB ou 50 capas por titular, 128 MiB/512 objetos no pool, 20 escritas/hora. Mantém reserva pendente em falha; valores são proposta para piloto, não configuração real autorizada.
- Arquivos locais SHA-256 permanecem offline; SQLite guarda referência/dados de viagem/rascunho. Rascunho salvo antes do seletor e recuperado ao reabrir o editor. Se Android encerrar durante seletor, reabrir o editor correspondente.

## Bloqueios para ativar — nuvem ainda não funcional
1. Bucket/prefixo e limites aprovados: [configuração IAM](SETUP.md). Conferir Block Public Access, ownership, criptografia, versioning, IAM mínima restrita ao prefixo, nenhuma alteração em objetos existentes. Não criar recurso pago nem usar bucket de casamento.
2. Registrar cliente público OAuth dedicado, PKCE, retorno exato na Conta Miau e assetlinks para certificado permanente Viagens. Auditar políticas do projeto existente para que tokens deste cliente não alcancem dados de outros apps. Validar Google e revogação/sessão.
3. Gerar e revisar migração do ledger via Supabase CLI, testar isolamento/quotas; aplicar produção somente com autorização específica. Edge candidato não promovido. Configurar credenciais restritas no servidor.
4. Completar remoção explícita de foto na nuvem e reconciliação de pendências com cerca de escrita: não liberar quota ou apagar versões até comprovar ausência de upload tardio. Sem endpoint de remoção nesta candidata; ativação continua desligada. Testar IAM, quotas, retries, limpeza, revogação e duas contas sintéticas sem dados pessoais.
5. Após gates e teste real, habilitar MIAU_VIAGENS_S3_ENABLED no servidor, MIAU_VIAGENS_COVER_CLOUD_ENABLED no workflow e ID público dedicado. Teste Android com APK oficial, sem build em PR.
6. Backup de todos os dados da viagem e compartilhamento entre viajantes seguem batches originais.

## Validação
Contrato: 13 testes aprovados via node --test backend/viagens-covers/*.test.mjs, JPEG sintético e adaptadores em memória. Ledger PG17 local descartável (reserva, conclusão, retry, limite, remoção idempotente, geração antiga não ressuscita, ACLs); não comprova IAM/rede/produção. Flutter 3.50.3 análise e 12 testes locais verdes; scaffold Android real gerado, sem compilar APK. EXIF via AndroidX 1.4.2 requer teste físico com oito orientações. Checagem Deno do adapter não concluída: dependências npm não resolveram no ambiente local. Validar o bundle antes do deploy. Nenhuma foto real enviada.

Referências oficiais: [OAuth e RLS](https://supabase.com/docs/guides/auth/oauth-server/token-security), [Supabase Edge auth](https://supabase.com/docs/guides/functions/auth-headers), [S3 conditional writes](https://docs.aws.amazon.com/AmazonS3/latest/userguide/conditional-writes.html), [ExifInterface](https://developer.android.com/jetpack/androidx/releases/exifinterface).
