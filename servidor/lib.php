<?php
/*
 * ME MIMEI para Garmin · Desenvolvido por Alequizao <alequizao.dev@gmail.com>
 * https://github.com/alequizao · © 2026 Alequizao. Todos os direitos reservados.
 */
require __DIR__ . '/config.php';

function db(): PDO {
  static $pdo = null;
  if ($pdo === null) {
    $pdo = new PDO('mysql:host=' . DB_HOST . ';dbname=' . DB_NAME . ';charset=utf8mb4', DB_USER, DB_PASS,
      [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION, PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC]);
    $pdo->exec("SET time_zone = '" . (new DateTime())->format('P') . "'");
  }
  return $pdo;
}

/* "Cuscuz com ovo" no grupo "Cuscuz" → sabor "Ovo" */
function sabor(string $nome, ?string $grupo): string {
  $s = trim($nome);
  if ($grupo !== null && $grupo !== '' && mb_strtolower(mb_substr($s, 0, mb_strlen($grupo))) === mb_strtolower($grupo)) {
    $s = preg_replace('/^(com|de|da|do)\s+/iu', '', trim(mb_substr($s, mb_strlen($grupo))));
  }
  $s = trim($s); if ($s === '') return 'Tradicional';
  return mb_strtoupper(mb_substr($s, 0, 1)) . mb_substr($s, 1);
}

function lanches(): array {
  $rows = db()->query("SELECT id, nome, grupo, porcao, kcal, icone, UNIX_TIMESTAMP(atualizado) v FROM lanches WHERE ativo=1 ORDER BY ordem, id")->fetchAll();
  return array_map(fn($l) => ['id' => (int)$l['id'], 'nome' => $l['nome'], 'grupo' => $l['grupo'] !== null && $l['grupo'] !== '' ? $l['grupo'] : null,
    'sabor' => sabor($l['nome'], $l['grupo']), 'porcao' => $l['porcao'], 'kcal' => (int)$l['kcal'],
    'icone' => $l['icone'] ? BASE_URL . '/icones/' . rawurlencode($l['icone']) . '?v=' . $l['v'] : null], $rows);
}

/* código aleatório de 8 letras por relógio, para o histórico na web (sem login) */
function codigoAparelho(string $aparelho): string {
  $st = db()->prepare("SELECT codigo FROM aparelhos WHERE aparelho=?"); $st->execute([$aparelho]);
  if ($c = $st->fetchColumn()) { db()->prepare("UPDATE aparelhos SET visto=NOW() WHERE codigo=?")->execute([$c]); return $c; }
  $abc = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
  for ($t = 0; $t < 10; $t++) {
    $c = ''; for ($i = 0; $i < 8; $i++) $c .= $abc[random_int(0, strlen($abc) - 1)];
    try { db()->prepare("INSERT INTO aparelhos (codigo, aparelho) VALUES (?,?)")->execute([$c, $aparelho]); return $c; }
    catch (PDOException $e) { $st->execute([$aparelho]); if ($x = $st->fetchColumn()) return $x; }
  }
  return '';
}
