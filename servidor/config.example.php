<?php
/*
 * ME MIMEI para Garmin · Desenvolvido por Alequizao <alequizao.dev@gmail.com>
 * https://github.com/alequizao · © 2026 Alequizao. Todos os direitos reservados.
 *
 * Copie para config.php e preencha. O config.php nunca vai para o Git.
 */
define('DB_HOST', '127.0.0.1');
define('DB_NAME', 'me_mimei');
define('DB_USER', 'usuario_do_banco');
define('DB_PASS', 'senha_do_banco');

// endereço público desta pasta, sem barra no fim (usado nas URLs dos ícones)
define('BASE_URL', 'https://seu-dominio.com/me-mimei');

// senha do painel do cardápio (admin.php). Gere o hash com:
// php -r 'echo password_hash("sua-senha", PASSWORD_DEFAULT), "\n";'
define('ADMIN_SENHA_HASH', '');

date_default_timezone_set('America/Maceio');
