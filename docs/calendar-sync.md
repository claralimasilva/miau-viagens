# Google Agenda — vínculo local e bidirecional

Em Ajustes → Integrações → Sincronizar Google Agenda, a pessoa concede acesso ao calendário do Android e escolhe explicitamente uma agenda Google gravável com sincronização ativa. Nenhum calendário é selecionado automaticamente. Há duas ações: criar um evento vinculado a uma atividade existente ou selecionar um evento existente no período de uma viagem e importá-lo como atividade vinculada. O editor externo manual continua disponível sem essa permissão.

O vínculo é deste aparelho. A identidade do calendário inclui a conta, o calendário e o ID Android; somente o hash da identidade, IDs, estado e hash da última versão conciliada são guardados no armazenamento seguro local. Esses metadados não fazem parte do backup. Título, local, início/fim, dia inteiro e fuso são os únicos campos sincronizados. A observação privada, categorias do roteiro, anexos, lembretes e outros dados não são enviados. Mudanças feitas na agenda são aplicadas por comparação do estado anterior do roteiro; mudanças concorrentes nos dois lados são mantidas até a pessoa resolver. Uma exclusão não apaga a outra cópia; o vínculo informa o estado e pode ser desligado. Operações de criação com resposta perdida ficam pendentes, sem tentativa automática de criar outra cópia.

O app sincroniza vínculos quando em primeiro plano, ao retornar da agenda e ao abrir/editar o roteiro. A sincronização do provedor com o Google é controlada pelo Android; não há garantia de tempo real. Não há job em segundo plano com o app fechado, nem OAuth direto adicional. A importação é seletiva; novos eventos não vinculados nunca entram automaticamente. Eventos recorrentes, exceções de recorrência, eventos de vários dias e horários ambíguos não são convertidos automaticamente. O seletor mostra até 100 eventos simples (entre até 500 registros consultados) numa viagem de até 365 dias.

## Validação física (Android com conta Google de teste)
1. Abrir Integrações e confirmar que a permissão só aparece após tocar em Permitir e escolher agenda.
2. Selecionar a agenda de teste e criar vínculo de uma atividade com fuso e duração. Conferir que existe exatamente um evento, sem observações privadas.
3. Editar nome/local/horário no Miau e conferir na Google Agenda depois de sincronizar o Android. Editar os mesmos campos na Google Agenda e retornar ao Miau; conferir que não criou uma segunda atividade.
4. Alterar os dois lados sem sincronizar; conferir conflito e resolver escolhendo explicitamente uma versão. Excluir um lado; verificar que o outro é preservado e desvincular.
5. Importar um evento existente de dia inteiro, repetir a seleção e verificar que não duplica. Tentar uma recorrência e um evento de vários dias. Revogar permissão e conferir que o roteiro continua disponível.
6. Repetir em tema claro/escuro e fonte ampliada, com conta Google desligada ou trocada e com fuso diferente do aparelho.
