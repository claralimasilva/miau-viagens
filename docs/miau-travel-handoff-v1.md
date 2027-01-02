# Contrato portátil local Miau Viagens v1

Este é um contrato de dados para transferência deliberada, sem autenticar a
procedência. Não concede autorização para gravar, parear, fazer login, acessar
dados da Conta Miau, compartilhar com o par ou efetuar chamadas externas.
Não reutiliza deep links OAuth, pareamento, fichas ou outras rotas antigas.

## Envelope

JSON UTF-8 canônico de no máximo 4096 bytes, produzido por
`TravelHandoff.encode()`:

```json
{"schema":"miau.travel.handoff","version":1,"target":"miau-carro","action":"road-trip-checklist","payload":{"title":"Fim de semana","start":"2027-07-15"}}
```

Campos extras, alvo/ação diferentes, versão desconhecida, chaves duplicadas,
datas inexistentes, caracteres de controle/direcionalidade e tamanhos
excessivos são rejeitados. Datas civis ISO, sem inferir hora, fuso ou local.
Não há identificador interno, ID de veículo/conta, token, dados financeiros,
acompanhantes, documentos, fotos, coordenadas, notas privadas ou diário.

| Alvo/ação | Campos autorizados | Efeito após o aceite do receptor |
| --- | --- | --- |
| miau-duo / plan | title, start, end, destination opcional e desmarcado | Preenche um novo plano (meta) no editor existente. Início na data; fim e destino em detalhes. O usuário revisa, salva e decide considerando as autorizações de Planos vigentes no Duo. |
| miau-carro / road-trip-checklist | title, start | Preenche somente nome e início de um novo checklist de viagem do veículo selecionado. Checklist e demais campos continuam sob controle do usuário; só o Salvar existente cria registro. |
| miau-remedios / medication-packing-period | start, end (até 366 dias) | **Contrato futuro**, receptor não implementado. Poderá calcular lista usando dados locais e conferência humana; nunca cria doses, altera prescrições, estoque ou alarmes por este contrato. Nenhum nome de medicamento é transferido. |
| miauboxd / travel-media-selection | title digitado explicitamente, mediaKind (book/movie/series/anime) | **Contrato futuro**, receptor não implementado. Poderá apresentar candidato para a lista de leitura/consumo, exigindo seleção da edição/obra pelo usuário. Não adiciona à biblioteca nem pesquisa automaticamente agora. |

Launcher: repositório/contrato oficial ainda não confirmado; sem botão
de transferência nem nome de pacote inventado.

## Transporte implementado

Área de transferência local: o remetente escolhe dados, abre prévia com
valores exatos, recebe aviso de visibilidade para outros apps e confirma
Copiar. O receptor é aberto manualmente. Candidatos separados no Carro e Duo
adicionam **Colar do Miau Viagens** apenas em novos formulários, validam
esquema/alvo e exibem nova confirmação. Não leem clipboard ao entrar, iniciar
ou retomar; não gravam até o Salvar normal, nem autoenviam dados. O conteúdo
é entrada não confiável, sem confiança em identidade do chamador; a
confirmação humana é indispensável. Repetir a colagem não cria duplicatas,
pois é somente preenchimento, mas o usuário pode intencionalmente salvar
um segundo registro novo. Não há sincronização contínua ou confirmação do
salvamento ao remetente. Os apps atualmente publicados não reconhecem
estes candidatos; não apresentar como integração direta concluída.

## Evolução para Intent explícita (não ativada)

A revisão dos manifests e código em 2027-01-02 não encontrou atividade de
importação de viagens publicada. Carro: pacote oficial br.com.miau.carro
(revisão eeb24198f37b398afab960c9f5098f3984d8bc5b). Duo:
br.com.miauapps.miau_couple (4fad0bd9bade485f2ac04f40e5d13ae32869ec0e).
Remédios: com.example.remedios_da_clara
(d43e1762cf11358d453e50dd299adcccfaa33395). As rotas existentes de Boxd
não importam este envelope. Não usar a ação VIEW, URLs ou componentes
de login/pareamento. Nenhuma mudança de manifesto nesta etapa.

Quando receptores e certificados públicos forem verificados e aprovados,
use ACTION_SEND explícito ao componente do receptor publicado, MIME
`application/vnd.miau.travel.handoff.v1+json` e EXTRA_TEXT com exatamente
o envelope acima. O remetente deve primeiro verificar disponibilidade do
componente via PackageManager, pacote oficial e digest SHA-256 do
certificado ativo do receptor contra assinatura oficial verificada. Sem pin
ou componente válido, mostrar indisponibilidade e oferecer colagem manual
somente por nova confirmação, sem fallback silencioso ou seletor amplo.
O receptor trata toda Intent como entrada não confiável (ACTION_SEND não
autentica quem a originou), descarta extras/URI/grants e valida ação, MIME,
limite e envelope; não abre cofre/autenticação, registra nada nem exibe plano
privado até desbloqueio. Encaminha apenas a prévia para o editor, com as
mesmas confirmações do transporte manual. Nenhuma permissão nova,
serialização de tokens, chamada a backend ou efeito automático.

## Validação

O codec Dart real é compartilhado byte a byte nos três checkouts candidatos.
`dart --disable-dart-dev tool/test_miau_travel_handoff.dart` exercita
round-trip, cada alvo errado, versão/chave duplicada/campo extra, datas
inválidas, período, caracteres de controle e limite. O wrapper flutter_test
permite executar no CI. QA físico pendente: copiar, alternar apps, cancelar,
colar, confirmar prévia, conferir formulário, salvar, testar texto inválido,
texto grande, 320 dp/fonte 2× e tema claro/escuro; no Duo testar cofre bloqueado e
categoria Planos autorizada/desautorizada. Não publicar os receptores
sem revisão em seus respectivos PRs.
