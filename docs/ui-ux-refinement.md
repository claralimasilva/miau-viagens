# Refinamento UI/UX — Miau Viagens

Base main 1777cd0dab68e089a9458f86d0603e748e280ecb, Batch 13 mesclado. Skills UX de uso real, auditoria Flutter, planejamento/entrega e padrão para novos apps, SDK 712668e8bbfe3070709da05e80efa31995450626.

## Mudanças propostas neste PR
- Início e Viagens: uma ação primária por cartão, capa reduzida na listagem, contagem regressiva, status e progresso real quando disponível. Lista preguiçosa preservada. Contadores dos filtros respeitam a busca. Central individual da viagem em modo leitura, lápis para editar e menu de compartilhamento. Roteiro, orçamento, reservas, bagagem, lugares, memórias e modo viagem continuam acessíveis; após edição, atualiza só a viagem; após exclusão, fecha a central. Reaproveita handlers e guardas existentes, sem duplicar módulos. Deep links aguardam a central fechar.
- Ajustes: aparência, conta, atualizações e Sobre em gavetas; backup e integrações como destinos. Footer usa cinco itens em uma linha com escala normal e duas linhas para texto ampliado. Preserva temas, paletas e ícones Phosphor existentes.
- Bagagem: remove contagem repetida, espaçamento entre controles; roteiro: alça de arraste com tooltip e alvo de toque de 48 dp, mantém alternativas de reordenar; Explorar: opções técnicas recolhidas; modo viagem: previsão antes das despesas; finanças: espaçamento e texto curto.
- Diário: galeria responsiva de miniaturas, toque para ampliar e menu de compartilhamento/exclusão. Passaporte: mapa/carimbos antes das estatísticas e conquistas recolhíveis; colaboração: participantes/permissões em gaveta. Backup: acesso direto à restauração e contagem de seleção, mantendo preflight e privacidade.
- Nenhuma migração, API, permissão, dependência, mudança de tema global ou ativação de backup remoto. Não alterar conteúdo armazenado.

## Limites e aceite
Este é o primeiro refinamento transversal, não redesenho integral de todos os formulários. Ainda revisar a compactação dos checklists extensos, edição somente sob demanda nos demais módulos, central de notificações e privacidade, fluxo dedicado de exportação/restauração, ações contextuais de reservas e finanças, ícones Phosphor internos adicionais (subset atual), contraste e medidas de performance. Não ampliar glyphs sem fonte oficial. Testes de navegação/tema, 320dp/2x e central escritos; executar CI original e teste físico Moto G86/A54 claro/escuro, teclado, gesto voltar, deep link frio/quente, edição e exclusão, filtros/scroll, cofre, galeria e backup. Não declarar QA visual ou medição de performance sem executar. Diagnóstico temporário de formatação somente PR, retirar antes de mesclar. Sem merge/publicação sem Clara.

## Complemento
- Ajustes de notificações (Android e precisão real) e privacidade; mantém callback OAuth montado mesmo na gaveta recolhida. Textos legais não aprovados não recebem links/aceite fictícios.
- Exportação e restauração separadas por seleção, sem perder dados de seleção e prévia; nuvem não ativada. Filtros de bagagem recolhíveis, detalhes financeiros sob demanda, título e espaçamento dos anexos, teclado/ação dos campos de viagem.
- CI anterior: 154 testes passaram, um timeout de settle na rolagem do teste de lembrete; ajuste de alinhamento e espera limitada conserva verificação do cancelamento real. Formatação anterior recuperada do CI. Novo CI ainda obrigatório; QA físico, iconografia além do subset atual e revisão integral de formulários/contraste continuam pendentes.

- Central e Ajustes passam a usar 15 SVGs Phosphor Regular oficiais, fixados no commit 2b75f3ad12b420c9504ef05df8d2564a28f8500e, licença MIT incluída. Tint do tema, sem depender de pacote/fontes adicionais. Ícones do footer preservados; conversão dos demais módulos ainda parcial.
