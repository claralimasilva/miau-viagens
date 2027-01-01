# Batch 1 — decisões e auditoria

Base da main: 769ecf159d3d8f51cc32a78660191fe334448d2f (orientações de agentes preservadas). SDK consultado: 712668e8bbfe3070709da05e80efa31995450626 (pin a validar no CI). Skills e padrão de novos apps consultados; ambiente local sem Flutter/Dart, portanto sem execução de formatter, analyzer, widgets ou APK. Não instalar ferramentas fora do CI autorizado. CI único em pull_request, somente qualidade, sem APK/segredos/publicação. Lockfile deverá ser resolvido e versionado no próximo ajuste autorizado; não alegar resolução reproduzível integral até isso ocorrer.

## Decisões
- Android primeiro. Identificador proposto br.com.miau.viagens; confirmar antes de assinar primeiro APK. Versão inicial 0.1.0+1, nunca alterar identidade para contornar atualização.
- Preferências em SQLite privado via Drift, schema v1; somente welcome, tema, paleta e aba. Sem migração destrutiva; futuras tabelas terão migrações explícitas. Escrita em uma instrução atômica; só confirma mudança após sucesso. Erro de leitura não recria/apaga arquivo; retry explícito. Sem rede.
- Tema do SDK e welcome real, seis paletas existentes e três modos de brilho; personalização por presets, não editor RGB. Rodapé com reflow 3/5 colunas, áreas de toque e páginas scrolláveis; IndexedStack preserva as árvores. Nenhum fluxo de conta ou cadastro fictício; telas futuras identificadas por estado vazio e batch.
- Ícone oficial do Astra solicitado por Clara em 01/01/2027: gatinha viajante com chapéu e mala. O pacote Android foi importado sem modificar a arte, com PNGs legados e redondos nas cinco densidades, camada adaptativa e XML Android 8+, e PNG 512 × 512 para a loja em `assets/branding/miau-viagens-512.png`. O SVG `assets/nana_viajante.svg` continua sendo ilustração interna. Máscara e instalação real ainda pendentes. Script gera template Android pinado e aplica os recursos; plataforma e wrapper Gradle precisam de validação antes do APK.
- Sem permissões novas, conta, Supabase, S3, FCM, mapas ou integração neste lote. Nenhum dado sintético em runtime.
- Repositório público autorizado por Clara. Assinatura permanente já provisionada no ambiente GitHub Actions `miau-viagens-release` restrito à main, com os secrets `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEYSTORE_ALIAS`, `ANDROID_KEY_PASSWORD` e a variável pública `ANDROID_EXPECTED_CERT_SHA256`; backup privado e certificado verificados. Não gerar nova chave. Ainda é preciso implementar e validar build oficial, versão monotônica, changelog, canal público de artefato/metadados sem API GitHub no celular, pipeline de main, qualidade, publicação idempotente e feed por último. Não criar manifesto de APK inexistente nem colocar segredos no repo. Gate permanece bloqueado até autorização e prova.

## Evidência planejada
| Fluxo | Evidência escrita | Execução |
|---|---|---|
| Welcome visitante + falha/recuperação | test/app_test.dart | CI pendente |
| Footer cinco abas, 320 dp, fonte 2x, temas manual/sistema, reabertura | test/app_test.dart | CI pendente |
| SQLite fecha/reabre, dados e atomicidade após falha CHECK | test/preferences_test.dart | CI pendente |
| Retomada física, scroll, contraste, máscara, fontes no aparelho e pacote | roteiro abaixo | pendente |

Auditoria estática: sem chamadas de rede, sem recarga em build, sem dados de exemplo; IndexedStack mantém estado; gravações concorrentes bloqueadas; errors preservam preferência anterior. Validação em widget não substitui ciclo de vida Android. Não há diálogos, teclado, OAuth, sync, anexos ou migração de dados de domínio neste batch. Não se afirma ausência de bugs sem CI.

QA físico quando autorizado: instalar APK oficial somente depois de assinatura/canal e CI; welcome visitante, trocar todas as abas, tema automático com sistema e modos manuais, paleta, fonte 2x, tamanho de exibição estreito, enviar a background/retomar, fechar/reabrir e conferir aba/tema, testar modo avião; conferir máscara e contraste. Não gerar APK de QA redundante. Sem merge ou publicação neste PR.
