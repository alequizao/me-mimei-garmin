<?php
/*
 * ME MIMEI para Garmin · Desenvolvido por Alequizao <alequizao.dev@gmail.com>
 * https://github.com/alequizao · © 2026 Alequizao. Todos os direitos reservados.
 *
 * API do relógio (POST JSON). Entrada: {aparelho, versao, kcal?, acao?, id?, pendentes?}
 *   acao "lanches" (padrão) → devolve cardápio e resumo do dia
 *   acao "apagar" {id}      → apaga um registro deste relógio (hoje ou ontem)
 *   pendentes [{lanche, qtd, chave, dia}] → registros feitos no relógio, inclusive sem internet
 * Saída: {ok, resumo{queimado, comido, saldo}, lanches[], hoje[], uso{}, recebidas[], codigo, dia}
 */
require __DIR__ . '/lib.php';
header('Content-Type: application/json; charset=utf-8');
header('Cache-Control: no-store');

$d = json_decode(file_get_contents('php://input'), true) ?: $_POST;
$ap = substr(preg_replace('/[^A-Za-z0-9_-]/', '', (string)($d['aparelho'] ?? '')), 0, 64);
if (strlen($ap) < 8) { http_response_code(403); echo '{"ok":false}'; exit; }

$recebidas = [];
if (!empty($d['pendentes']) && is_array($d['pendentes'])) {
  $stL = db()->prepare("SELECT id, nome, kcal FROM lanches WHERE id=?");
  $ins = db()->prepare("INSERT IGNORE INTO consumo (aparelho, lanche_id, nome, qtd, kcal, data, chave) VALUES (?,?,?,?,?,?,?)");
  foreach (array_slice($d['pendentes'], 0, 50) as $p) {
    if (!is_array($p)) continue;
    $chave = substr(preg_replace('/[^A-Za-z0-9_:-]/', '', (string)($p['chave'] ?? '')), 0, 40);
    if (strlen($chave) < 6) continue;
    $stL->execute([(int)($p['lanche'] ?? 0)]); $l = $stL->fetch();
    if (!$l) { $recebidas[] = $chave; continue; } // lanche removido do cardápio: descarta
    $qtd = in_array((float)($p['qtd'] ?? 1), [0.5, 1.0, 2.0], true) ? (float)$p['qtd'] : 1.0;
    $dia = preg_match('/^\d{4}-\d{2}-\d{2}$/', (string)($p['dia'] ?? '')) ? $p['dia'] : date('Y-m-d');
    if ($dia > date('Y-m-d') || $dia < date('Y-m-d', strtotime('-7 days'))) $dia = date('Y-m-d');
    $ins->execute([$ap, $l['id'], $l['nome'], $qtd, (int)round($l['kcal'] * $qtd), $dia, $chave]);
    $recebidas[] = $chave;
  }
}
if (($d['acao'] ?? '') === 'apagar') {
  db()->prepare("DELETE FROM consumo WHERE id=? AND aparelho=? AND data >= CURDATE() - INTERVAL 1 DAY")->execute([(int)($d['id'] ?? 0), $ap]);
}

$st = db()->prepare("SELECT COALESCE(SUM(kcal),0) FROM consumo WHERE aparelho=? AND data=CURDATE()"); $st->execute([$ap]);
$comido = (int)$st->fetchColumn();
$queimado = isset($d['kcal']) && is_numeric($d['kcal']) ? max(0, min(20000, (int)$d['kcal'])) : 0;

$st = db()->prepare("SELECT id, nome, qtd, kcal FROM consumo WHERE aparelho=? AND data=CURDATE() ORDER BY id DESC LIMIT 30"); $st->execute([$ap]);
$hoje = array_map(fn($c) => ['id' => (int)$c['id'], 'nome' => $c['nome'], 'qtd' => (float)$c['qtd'], 'kcal' => (int)$c['kcal']], $st->fetchAll());
$st = db()->prepare("SELECT lanche_id, COUNT(*) n FROM consumo WHERE aparelho=? AND data >= CURDATE() - INTERVAL 60 DAY GROUP BY lanche_id"); $st->execute([$ap]);
$uso = []; foreach ($st->fetchAll() as $u) $uso[(string)$u['lanche_id']] = (int)$u['n'];

echo json_encode([
  'ok' => true,
  'resumo' => ['queimado' => $queimado, 'comido' => $comido, 'saldo' => max(0, $queimado - $comido)],
  'lanches' => lanches(), 'hoje' => $hoje, 'uso' => (object)$uso, 'recebidas' => $recebidas,
  'codigo' => codigoAparelho($ap), 'dia' => date('Y-m-d'),
], JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
