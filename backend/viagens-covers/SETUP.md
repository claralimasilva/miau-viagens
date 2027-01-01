# Configuração aprovada para as capas privadas (piloto)

Clara autorizou em 01/01/2027 o bucket privado já existente do Miauboxd, sem criar outro bucket, com prefixo exclusivo:
- Bucket: bucket privado do Miauboxd autorizado (nome entregue em particular)
- Região: us-east-2 (Ohio)
- Prefixo: miau-viagens/covers-v1/
- Limites: 32 MiB por conta, 128 MiB de imagens no pool, até 1 MiB por capa; 50 capas/conta, 512 objetos ativos no pool. Limite de 2048 gerações (incluindo selos vazios), para impedir criação ilimitada de objetos; revisão manual se atingir o teto.
- A autorização é para preparar o acesso e o piloto; não ampliá-la para ler, alterar, apagar ou listar ebooks, backup do Miauyomi, casamento ou outros prefixos.

## AWS — administrador do bucket

1. Confirme que se trata da conta/bucket autorizado, na região indicada, com Versioning Enabled, Block Public Access habilitado e Object Ownership compatível com acesso privado. **Não altere os padrões do bucket compartilhado** ou lifecycle de outros objetos.
2. Crie uma identidade IAM exclusiva para este serviço, nome sugerido miau-viagens-covers, sem acesso de console, sem grupos/permissões de outros aplicativos. Aplique somente a política em [iam-policy.template.json](iam-policy.template.json) (substitua o marcador APPROVED_PRIVATE_MIAU_BUCKET pelo bucket aprovado; política preenchida entregue em particular). Se outro mecanismo de identidade já existisse para o serviço, valide o escopo antes de reutilizar. Não conceda AdministratorAccess, AmazonS3FullAccess ou leitura global de bucket. A política não permite alterar a configuração do bucket.
3. O serviço não precisa de ListBucket genérico. Só lista versões sob seu prefixo e exclui versões exatas de seus objetos; o selo corrente vazio permanece e não pode ser eliminado por lifecycle. Envio usa HTTPS + AES256 + PUT condicional. Teste o principal com objeto sintético do prefixo e simulação de IAM negando todos os outros prefixos. Nunca testar lendo dados de terceiros.
4. Se for necessário usar access key de serviço (runtime Supabase), gere-a para a identidade exclusiva e configure diretamente no painel privado de Edge Function secrets do projeto Miau Apps. Não enviar valores pelo chat, GitHub, APK, logs ou documentos. Rotacione quando necessário; se houver identidade temporária suportada, preferi-la. O acesso do runtime deve continuar desligado durante a preparação.
5. Secrets do servidor (nomes apenas): MIAU_VIAGENS_AWS_ACCESS_KEY_ID, MIAU_VIAGENS_AWS_SECRET_ACCESS_KEY (e MIAU_VIAGENS_AWS_SESSION_TOKEN apenas para sessão temporária), MIAU_VIAGENS_S3_BUCKET e MIAU_VIAGENS_S3_APPROVED_BUCKET com o mesmo valor privado aprovado, MIAU_VIAGENS_S3_REGION=us-east-2, MIAU_VIAGENS_OAUTH_CLIENT_ID dedicado. MIAU_VIAGENS_S3_ENABLED=false até auditoria e piloto. A chave pública do app não é credencial AWS.

## Conta Miau e Supabase — etapas separadas
- Cliente OAuth 2.1 público dedicado Viagens, PKCE obrigatório, redirect HTTPS exato https://miau-conta.vercel.app/callback/miau-viagens. Não reutilizar IDs de outros apps. Cliente dedicado cadastrado em 01/01/2027, ID público `3bee197a-a755-40b8-aee8-c755012e040e`, sem consentimentos ativos. A autorização do portal continua bloqueada. A candidata de isolamento no PR #17 da Conta Miau cria a prova booleana de consentimento/sessão atual e mantém Viagens desativado. Adicionar retorno web/app link com pacote br.com.miau.viagens e SHA-256 do certificado permanente já verificado; Google usa o portal central. Auditar RLS dos demais apps antes de emitir tokens.
- Migração candidata em [ledger.candidate.sql](ledger.candidate.sql); criar migração oficial somente após aprovação e teste real isolado. Nenhuma alteração de produção desta candidata.
- Edge Function privada de autenticação de usuário Miau Viagens; deploy dos fontes index.ts, contract.mjs, seal.mjs, oauth-proof.mjs somente após aprovação. A configuração exige bucket/região exatos. Não expor endpoints com acesso service_role sem verificação de JWT, client_id e proprietário.
- Depois do teste real com duas contas sintéticas e remoção versionada, ativar o servidor; somente depois ativar a flag do workflow MIAU_VIAGENS_COVER_CLOUD_ENABLED e o ID público do cliente OAuth. Build APK apenas na main, jamais no PR.

## Exclusão
A exclusão no catálogo em nuvem esconde imediatamente a referência, mas mantém a reserva até o S3 confirmar que só resta o selo vazio corrente. O servidor instala um selo com PUT condicional no objeto de geração exata e retira apenas versões históricas do mesmo objeto por VersionId; o selo impede qualquer PUT atrasado anterior de ressuscitar uma foto. Reenvio da mesma foto após exclusão usa uma geração nova. Não apagar selos nem usar lifecycle genérico. Fotos locais continuam como estavam; a exclusão da nuvem é ação explícita e separada.

Acesso ao painel AWS pelo navegador da Nana retornou HTTP 403; a política é preparada, não aplicada. Não há credenciais reais neste repositório. O administrador precisa conceder a identidade e configurar os secrets privados antes do piloto.

Referências oficiais: [condicional S3/IAM](https://docs.aws.amazon.com/AmazonS3/latest/userguide/conditional-writes-enforce.html), [OAuth e RLS](https://supabase.com/docs/guides/auth/oauth-server/token-security).

## Evidência do piloto real de S3

Em 01/01/2027 foi realizado um piloto restrito, com uma imagem fictícia, no bucket aprovado. Conexão/versão Ohio, PUT/GET com SHA-256, bloqueio de leitura e exclusão entre dois perfis **simulados**, remoção e rejeição de PUT tardio passaram; todas as versões sintéticas foram retiradas, e a função de teste foi fechada (HTTP 410). Sem IAM amplo, sem fotos do usuário, nenhum dado dos outros apps. A integração real com o cliente OAuth, o ledger e as proteções candidatas ainda exige validação e autorização específicas.
