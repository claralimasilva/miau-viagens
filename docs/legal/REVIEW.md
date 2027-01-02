# Checklist anterior à ativação · revisão da Clara
Os dois arquivos são rascunhos e **não são documentos vigentes**.

Confirmar em revisão jurídico-operacional antes de publicar:
- Clara confirmou identificação pública da responsável Clara Cavalcante e o contato contamiauapps@gmail.com. Validar procedimento para pedidos LGPD, público e eventual uso por menores;
- base legal e finalidade por fluxo, inclusive dados de terceiros/sensíveis, especialmente dados mantidos somente no dispositivo e atuação real do operador;
- política do portal Conta Miau que vale para esta integração, condições de desligamento e procedimento de exclusão da conta, inclusive cópias e grupos compartilhados;
- papéis de cada provedor, regiões reais, transferência internacional e salvaguardas, retenção de dados, backups e logs, e regras de eliminação de S3/Supabase/FCM. Não presumir prazo de sete dias para servidor só porque o cache offline do app dura sete dias;
- conferir recursos efetivamente distribuídos: backup cifrado remoto proposto (16 MiB, 3 versões por conta/7 dias, pool global 256 MiB) e agenda com vínculo explícito, importação/exportação seletiva e integrações com prévia e confirmação. Validar retenção/eliminação real, ausência ou presença de telemetria/analytics e fluxo de notificações;
- manter consulta a documentos públicos mesmo sem conta e em links HTTPS estáveis; versões imutáveis e data de vigência definida depois de aprovar os textos. O app guarda somente aceite dos termos e ciência do aviso, separados; ações contextuais de compartilhamento, S3, agenda, mapas e notificações não herdam esse registro.

Fontes consultadas: [LGPD, Lei 13.709/2018, texto compilado](https://planalto.gov.br/ccivil_03/_ato2015-2018/2018/lei/l13709compilado.htm), especialmente arts. 6–9, 18, 33 e 46; [ANPD, Titular de Dados](https://www.gov.br/anpd/pt-br/assuntos/titular-de-dados), [direitos dos titulares](https://www.gov.br/anpd/pt-br/assuntos/titular-de-dados/direito-dos-titulares). Este rascunho não representa parecer jurídico ou certificação de conformidade.

Base técnica: docs/batches 2, 5, 7, 9, 10, 11, SDK miau-privacy.md e conta-miau.md no pin 712668e8bbfe3070709da05e80efa31995450626. Conferir os detalhes de mudança de escopo antes de ativar.

Conta Miau: revisão do repositório no commit 547ddb3f90be8b350dd7c438d3817510d4209aa3 (README OAuth e página de autorização) confirma o portal dedicado com autenticação Google e e-mail, isolamento por cliente/identidade e revisão de revogação. Não foi localizado documento jurídico autônomo nesse repositório; sua existência pública e URL precisam ser confirmadas pela Clara, e não serão inventadas.
