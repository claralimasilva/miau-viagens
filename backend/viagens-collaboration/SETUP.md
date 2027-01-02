# Implantação da colaboração (Batch 10)

## Escopo e pré-condições

A migração `install.sql` cria apenas o esquema privado `viagens_collab`, cinco
tabelas de colaboração e o RPC exposto `public.viagens_collaboration_v1(text,
jsonb)`, além da implementação privada. Não altera tabelas nem Auth dos outros
apps, não cria Edge Function, bucket, chave de serviço, novo projeto ou
assinatura Android. O esquema privado não deve entrar na lista de schemas
expostos do PostgREST.

Preflight somente leitura no projeto Supabase existente `gpdlrimrskohvgcanuod`
(02/01/2027 UTC):

- PostgreSQL 17.12; esquema e RPC alvo não existiam.
- `auth.jwt()`, `auth.sessions` e `auth.oauth_clients` existem; os campos
  utilizados pela validação de sessão e exclusão de conta foram confirmados.
- Cliente OAuth público PKCE dedicado ativo: `3bee197a-a755-40b8-aee8-c755012e040e`,
  método `none`, callback único `https://miau-conta.vercel.app/callback/miau-viagens`.
  Esse identificador não é segredo. A distribuição oficial deve confirmar o
  mesmo client ID com a configuração de release existente.
- O papel de execução `postgres` possui SELECT nas tabelas Auth usadas,
  REFERENCES em `auth.users` e CREATE no schema `public`.
- A configuração dos schemas Data API não pôde ser obtida por
  `current_setting('pgrst.db_schemas', true)`. Conferir no painel do projeto
  antes/depois da migração: `public` disponível no Data API, `viagens_collab`
  não exposto. Não modificar a lista de outros schemas.
- O formato dos claims OAuth `client_id` e `session_id` está documentado
  em https://supabase.com/docs/guides/auth/oauth-server/token-security.

A função privada verifica ambos os claims assinados, a correspondência com
a sessão existente do mesmo usuário e cliente OAuth, a validade da sessão e a
conta ativa não anônima. Login direto ou token de outro Miau App não serve.
Além disso cada operação exige propriedade ou papel no grupo; acesso negado
usa SQLSTATE 42501. O RPC invoker concede EXECUTE somente a authenticated;
as tabelas privadas têm RLS ligada e sem grant direto para clientes. Não
usar `SET request.jwt.claims` com IDs de pessoas reais como forma de teste
de produção. Os testes automatizados usam contas e sessões sintéticas em
PostgreSQL descartável.

## Limites e concorrência

- Conta: até 30 grupos próprios e 50 espaços totais (grupos próprios + outros).
- Grupo: até 50 convidados, 20 convites válidos, 200 itens e 120.000 bytes JSON
  no servidor; o app mantém limite conservador. Projeto: 256 grupos simultâneos
  no pool compartilhado. Criação de grupos e ingresso usam lock por conta; a
  nova alocação de grupo usa lock global dedicado para a cota. Convites são
  hashes de tokens de uso único, expiração 24h, proibido divulgar o token em logs.
- Toda mutação/snapshot tem lock de linha do grupo; CAS por revisão e recibo por
  operação e usuário. Retenção dos últimos 1000 recibos por grupo, retry muito
  antigo retorna conflito e não reaplica; revogar/sair incrementa revisão,
  impedindo reaproveitar uma base antiga depois de um novo convite. UUID excluído
  recebe tombstone SHA-256 por 30 dias (sem identificador de usuário), impedindo
  a recriação por retry atrasado; pool de tombstones limitado a 1024 mais os
  grupos existentes, limpeza de expirados em novas alocações.
- `list` retorna `revision` e `peerRevision`; o segundo é o último número de
  revisão em que outro participante fez mudança real do snapshot. Guardamos
  somente os últimos dois atores distintos privados, não expostos, para o
  marcador sobreviver à poda de recibos. Repetição idempotente e envio de JSON
  idêntico não alteram o marcador. O cliente não deve anunciar seu próprio envio.
  Não há garantia de entrega imediata de notificação: a execução periódica
  também depende do Android, rede e sessão.

## Procedimento seguro

1. Verificar o schema de produção e cliente OAuth, a configuração Data API e
   o SHA exato do arquivo revisado. Rodar contrato descartável (PostgreSQL 17)
   e CI do PR. Nunca rodar `test-bootstrap.sql` ou `test.sql` no projeto real.
2. Com autorização para o projeto existente, aplicar a migração exata uma
   única vez. O arquivo abre transação e falha em colisões de schema, cliente
   OAuth incompatível ou objetos já existentes. O `NOTIFY pgrst` atualiza
   cache do schema sem mexer nas configurações. Não reaplicar após falha
   sem inspecionar todos os objetos existentes.
3. Validar apenas metadados: função em public SECURITY INVOKER, implementação
   privada SECURITY DEFINER com search_path vazio, cinco tabelas RLS, sem
   grants anon/authenticated/public nas tabelas, EXECUTE negado a anon. Rodar
   advisor de segurança (filtrar novos achados da colaboração) e conferir
   Data API: chamar ação `list` sem sessão com chave publishable existente
   deve rejeitar 401/403. Uma resposta 404 ainda exige checar exposição/cache.
   Não imprimir token/session IDs de pessoas.
4. Validação física antes de considerar concluído: dois usuários reais
   voluntários, logados via Conta Miau do próprio Viagens, e uma viagem fictícia
   para testar convite, sincronia e notificação, redes distintas, leitura
   offline, revogação explícita, tentativa como leitor e posterior remoção do
   grupo de teste. Validar que nenhum cofre, reserva, diário ou foto pessoal
   aparece no grupo. A confirmação de funcionamento da API, a migração e a
   validação física são etapas distintas.

## Bloqueio/rollback sem perda de dados

Se houver problema de segurança após a implantação, desabilitar o acesso com
aprovação e preservar grupos e filas; não excluir tabelas, usuários nem alterar
o restante do projeto. O comando reversível de emergência (não executado
automaticamente):

```sql
begin;
revoke execute on function public.viagens_collaboration_v1(text,jsonb) from public,anon,authenticated;
revoke execute on function viagens_collab.dispatch(text,jsonb) from public,anon,authenticated;
notify pgrst, 'reload schema';
commit;
```

A reativação também exige revisão e autorização; conceder somente EXECUTE
a authenticated nas duas funções depois de sanar o problema. Não usar
`DROP SCHEMA ... CASCADE` como rollback de produção.

## Evidência automatizada

Contrato local executado em PostgreSQL 17.12 (Debian), utilizando backend
stand-alone porque o ambiente não permite socket de servidor. A fixture
`test-bootstrap.sql` e o contrato completo `test.sql` executaram sem ERROR/FATAL
e retornaram `collaboration-contract-ok`. O contrato cobre permissões, papéis,
tokens de cliente/sessão incorretos, revogação/reconvite, idempotência, CAS,
convite de uso único, quotas, retenção de recibos e marcador do último editor.
A serialização é explícita no SQL; a corrida em conexões concorrentes reais
e os claims de tokens efetivamente emitidos continuam pendentes de validação.
