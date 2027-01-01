# Miau Viagens

Organizador de viagens pessoais, em casal ou grupo. Local-first; não é agência de turismo.

Batch 1: welcome, navegação, identidade, preferências persistentes SQLite/Drift e estados iniciais honestos. Nenhuma viagem fictícia, conta ou integração simulada.

- [Matriz de aceite dos 13 batches](docs/aceite.md)
- [Decisões e verificação do Batch 1](docs/batch-1.md)
- [Instruções de agentes](AGENTS.md)

Flutter 3.50.3 / Dart >=3.14.3. SDK pinado. Em ambiente já preparado: `flutter pub get`, `dart format --output=none --set-exit-if-changed lib test`, `flutter analyze --no-pub`, `flutter test --no-pub`.
O script `tool/prepare_android.sh` prepara a plataforma a partir do template Flutter pinado, sem assinar/publicar; consulte docs/batch-1.md. A assinatura permanente está cadastrada no ambiente protegido `miau-viagens-release`; o build oficial e o canal de atualização ainda precisam ser implementados e validados. Não distribua APK debug como oficial.

Desenvolvido por: Clara Cavalcante.
