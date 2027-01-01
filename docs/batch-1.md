# Batch 1 — decisões e auditoria

Base da main: 769ecf159d3d8f51cc32a78660191fe334448d2f (orientações de agentes preservadas). SDK consultado: 712668e8bbfe3070709da05e80efa31995450626 (pin a validar no CI). Skills e padrão de novos apps consultados; ambiente local sem Flutter/Dart, portanto sem execução de formatter, analyzer, widgets ou APK. Não instalar ferramentas fora do CI autorizado. CI único em pull_request, somente qualidade, sem APK/segredos/publicação. Lockfile deverá ser resolvido e versionado no próximo ajuste autorizado; não alegar resolução reproduzível integral até isso ocorrer.

## Decisões
- Android primeiro. Identificador proposto br.com.miau.viagens; confirmar antes de assinar primeiro APK. Versão inicial 0.1.0+1, nunca alterar identidade para contornar atualização.
- Preferências em SQLite privado via Drift, schema v1; somente welcome, tema, paleta e aba. Sem migração destrutiva; futuras tabelas terão migrações explícitas. Escrita em uma instrução atômica; só confirma mudança após sucesso. Erro de leitura não recria/apaga arquivo; retry explícito. Sem rede.
- Tema do SDK e welcome real, seis paletas existentes e três modos de brilho; personalização por presets, não editor RGB. Rodapé com reflow 3/5 colunas, áreas de toque e páginas scrolláveis; IndexedStack preserva as árvores. Nenhum fluxo de conta ou cadastro fictício; telas futuras identificadas por estado vazio e batch.
- Arte original vetorial gato/mala com rosa, lilás, creme, dourado, ameixa; não copiada da galeria. É proposta de arte do launcher, ainda sem confirmação visual de Clara ou teste de máscara/instalação. SVG e overlays Android legado/adaptativo já versionados; câmera/passaporte/roupas temáticas e ajustes finos ficam para acabamento. Script gera template Android pinado em ambiente preparado e aplica recursos; plataforma gerada e wrapper Gradle ainda precisam ser versionados e conferidos antes de APK. Não executar release via template/debug.
- Sem permissões novas, conta, Supabase, S3, FCM, mapas ou integração neste lote. Nenhum dado sintético em runtime.
- Repo privado permanece privado. Antes do primeiro APK oficial: escolher canal público de artefatos/metadados existente autorizado, confirmar pacote e certificado, provisionar assinatura permanente de forma privada e recuperável, estabelecer versionCode monotônico, changelog, atualização pelo SDK/adaptador Android, pipeline de main com filtro negativo de docs/CI, qualidade e validação do artefato, publicação idempotente, feed por último. Não criar manifesto público de APK inexistente; nada de tokens no app. Gate permanece bloqueado até autorização e prova.

## Evidência planejada
| Fluxo | Evidência escrita | Execução |
|---|---|---|
| Welcome visitante + falha/recuperação | test/app_test.dart | CI pendente |
| Footer cinco abas, 320 dp, fonte 2x, temas manual/sistema, reabertura | test/app_test.dart | CI pendente |
| SQLite fecha/reabre, dados e atomicidade após falha CHECK | test/preferences_test.dart | CI pendente |
| Retomada física, scroll, contraste, máscara, fontes no aparelho e pacote | roteiro abaixo | pendente |

Auditoria estática: sem chamadas de rede, sem recarga em build, sem dados de exemplo; IndexedStack mantém estado; gravações concorrentes bloqueadas; errors preservam preferência anterior. Validação em widget não substitui ciclo de vida Android. Não há diálogos, teclado, OAuth, sync, anexos ou migração de dados de domínio neste batch. Não se afirma ausência de bugs sem CI.

QA físico quando autorizado: instalar APK oficial somente depois de assinatura/canal e CI; welcome visitante, trocar todas as abas, tema automático com sistema e modos manuais, paleta, fonte 2x, tamanho de exibição estreito, enviar a background/retomar, fechar/reabrir e conferir aba/tema, testar modo avião; conferir máscara e contraste. Não gerar APK de QA redundante. Sem merge ou publicação neste PR.
