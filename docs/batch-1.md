# Batch 1 — decisões e auditoria

Base da main: 769ecf159d3d8f51cc32a78660191fe334448d2f (orientações de agentes preservadas). SDK consultado: 712668e8bbfe3070709da05e80efa31995450626 (pin a validar no CI). Skills e padrão de novos apps consultados; Flutter 3.50.3/Dart 3.14.3 reais utilizados para gerar lockfile, formatar, analisar, testar e gerar scaffold local. A geração real do scaffold foi conferida localmente. CI em pull_request valida apenas formatação, análise, lockfile e testes; a compilação Android ocorre exclusivamente na main após o gate de qualidade, exceto mudanças exclusivamente documentais. O lockfile de dependências é versionado e o CI exige sua resolução sem alterações.

## Decisões
- Android primeiro. Identificador fixado br.com.miau.viagens; o pipeline verifica pacote e certificado antes de publicar. Versão inicial 0.1.0+1, nunca alterar identidade para contornar atualização.
- Preferências em SQLite privado via Drift, schema v1; somente welcome, tema, paleta e aba. Sem migração destrutiva; futuras tabelas terão migrações explícitas. Escrita em uma instrução atômica; só confirma mudança após sucesso. Erro de leitura não recria/apaga arquivo; retry explícito. Sem rede.
- Tema do SDK e welcome real, seis paletas existentes e três modos de brilho; personalização por presets, não editor RGB. Rodapé com reflow 3/5 colunas, áreas de toque e páginas scrolláveis; IndexedStack preserva as árvores. Nenhum fluxo de conta ou cadastro fictício; telas futuras identificadas por estado vazio e batch.
- Ícone oficial do Astra solicitado por Clara em 01/01/2027: gatinha viajante com chapéu e mala. O pacote Android foi importado sem modificar a arte, com PNGs legados e redondos nas cinco densidades, camada adaptativa e XML Android 8+, e PNG 512 × 512 para a loja em `assets/branding/miau-viagens-512.png`. O SVG `assets/nana_viajante.svg` continua sendo ilustração interna. Máscara e instalação real ainda pendentes. Script gera template Android pinado e aplica os recursos; plataforma, manifesto, ícones, bridge do atualizador e wrapper Gradle gerados e conferidos com Flutter 3.50.3 real; compilação oficial na main ainda pendente.
- Apenas Internet e autorização Android de instalação de APK para o atualizador; sem conta, Supabase, S3, FCM, mapas ou integrações de domínio neste lote. Nenhum dado sintético em runtime.
- Repositório público autorizado por Clara. Assinatura permanente já provisionada no ambiente GitHub Actions `miau-viagens-release` restrito à main, com os secrets `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEYSTORE_ALIAS`, `ANDROID_KEY_PASSWORD` e a variável pública `ANDROID_EXPECTED_CERT_SHA256`; backup privado e certificado verificados. Não gerar nova chave. Pipeline, versão monotônica, release e feed público adicionados (veja docs/release.md); primeiro build oficial pendente de CI e merge. Antes dele, o feed informa not-published. Não colocar segredos no repo.

## Compatibilidade das dependências
- Flutter 3.50.3 tornou IconData final. Os cinco ícones Phosphor Regular preservam os glifos originais em fonte local reduzida, com licença MIT e IconData nativo, sem importar a biblioteca incompatível. Drift 2.36 resolve SQLite 3.x com native assets; retirado sqlite3_flutter_libs legado de SQLite 2.x para não empacotar bibliotecas duplicadas.

## Evidência local e pendências
| Fluxo | Evidência escrita | Execução |
|---|---|---|
| Welcome visitante + falha/recuperação | test/app_test.dart | Local aprovado; CI pendente |
| Footer cinco abas, 320 dp, fonte 2x, temas manual/sistema, reabertura | test/app_test.dart | Local aprovado; CI pendente |
| SQLite fecha/reabre, dados e atomicidade após falha CHECK | test/preferences_test.dart | Local aprovado; CI pendente |
| Atualizador: cache, offline, consentimento e ações 320 dp / 2x | test/app_update_test.dart | Local aprovado; CI pendente |
| Retomada física, scroll, contraste, máscara, fontes no aparelho e pacote | roteiro abaixo | pendente |

Auditoria: formatter sem alterações, analyzer sem avisos e 7 testes locais aprovados. A única rede neste Batch é a consulta do atualizador ao feed público e o download explícito do APK; sem recarga em build, sem dados de exemplo; IndexedStack mantém estado; gravações concorrentes bloqueadas; errors preservam preferência anterior. Validação em widget não substitui ciclo de vida Android. Não há diálogos, teclado, OAuth, sync, anexos ou migração de dados de domínio neste batch. Não se afirma ausência de bugs sem CI.

QA físico quando autorizado: instalar APK oficial somente depois de assinatura/canal e CI; welcome visitante, trocar todas as abas, tema automático com sistema e modos manuais, paleta, fonte 2x, tamanho de exibição estreito, enviar a background/retomar, fechar/reabrir e conferir aba/tema, testar modo avião; conferir máscara e contraste. Não gerar APK de QA redundante. A publicação ocorre somente após merge na main e CI verde.
