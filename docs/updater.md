# Atualizador do Miau Viagens (Android oficial)

O aplicativo consulta o manifesto público estático em `https://raw.githubusercontent.com/claralimasilva/miau-viagens/release-feed/version.json`, sem chamar a API REST do GitHub. Faz checagem ao entrar/retomar e mantém a última consulta válida por seis horas, com verificação manual em Ajustes. Erro de rede não bloqueia o aplicativo offline. O marcador `not-published` não oferece um APK nem afirma que a versão instalada é atual.

A ponte Android verifica esquema, identificador do app, package name, SHA-256 e certificado permanente fixo; só aceita versionCode maior que o instalado. Não segue redirecionamentos do manifesto. Downloads usam HTTPS e hosts oficiais permitidos, limite de 300 MiB e timeouts; o hash e o pacote/versão/certificado do APK são verificados antes de manter a cópia em cache privado. O APK salvo precisa passar novamente pela validação do manifesto, hash e assinatura antes da instalação.

A consulta não baixa nem instala arquivos automaticamente. Em Ajustes, toque em Baixar APK e, após confirmação da gravação, Instalar atualização. A autorização do Android é pedida somente nesse segundo toque e não dispara instalação automática ao retornar. O instalador do Android confirma a instalação; não há desinstalação, troca de assinatura, fallback para debug, permissões de armazenamento, localização ou conta. Sem dados de viagem enviados.

O scaffold gerado recebe Internet e REQUEST_INSTALL_PACKAGES, FileProvider privado limitado ao cache de atualizações, bridge Java e integração Kotlin. O usuário pode testar em APK oficial: verificar a versão, baixar versão posterior e atualizar por cima da instalação sem perder dados; testar offline, rejeitar instalação desconhecida, conceder e retornar, cancelar instalador, e garantir atualização rejeitada com hash/certificado inválido. Esses testes em aparelho exigem dois APKs oficiais sucessivos e não são comprovados pelo teste de widget.

