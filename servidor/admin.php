<?php
/*
 * ME MIMEI para Garmin · Desenvolvido por Alequizao <alequizao.dev@gmail.com>
 * https://github.com/alequizao · © 2026 Alequizao. Todos os direitos reservados.
 *
 * Painel do cardápio: cadastrar, editar, ordenar, ativar/desativar e apagar lanches, com ícone PNG.
 * O que muda aqui aparece em todos os relógios na próxima vez que o app abrir — sem nova versão.
 */
require __DIR__ . '/lib.php';
session_set_cookie_params(['httponly' => true, 'samesite' => 'Lax', 'secure' => !empty($_SERVER['HTTPS'])]);
session_start();
header('X-Robots-Tag: noindex');
$h = fn($s) => htmlspecialchars((string)$s, ENT_QUOTES, 'UTF-8');
if (empty($_SESSION['csrf'])) $_SESSION['csrf'] = bin2hex(random_bytes(16));
$msg = '';

if (isset($_GET['sair'])) { session_destroy(); header('Location: admin.php'); exit; }
if (empty($_SESSION['ok'])) {
  if ($_SERVER['REQUEST_METHOD'] === 'POST' && isset($_POST['senha'])) {
    usleep(400000);
    if (ADMIN_SENHA_HASH !== '' && password_verify((string)$_POST['senha'], ADMIN_SENHA_HASH)) { session_regenerate_id(true); $_SESSION['ok'] = 1; header('Location: admin.php'); exit; }
    $msg = ADMIN_SENHA_HASH === '' ? 'Defina ADMIN_SENHA_HASH no config.php.' : 'Senha incorreta.';
  }
  $tela = 'login';
} else {
  $tela = 'painel';
  if ($_SERVER['REQUEST_METHOD'] === 'POST') {
    if (!hash_equals($_SESSION['csrf'], (string)($_POST['csrf'] ?? ''))) { http_response_code(400); exit('Sessão expirada. Recarregue a página.'); }
    $id = (int)($_POST['id'] ?? 0);
    if (($_POST['acao'] ?? '') === 'apagar' && $id) {
      db()->prepare("DELETE FROM lanches WHERE id=?")->execute([$id]); $msg = 'Lanche apagado.';
    } elseif (($_POST['acao'] ?? '') === 'salvar') {
      $nome = trim(mb_substr((string)$_POST['nome'], 0, 40)); $grupo = trim(mb_substr((string)$_POST['grupo'], 0, 40));
      $porcao = trim(mb_substr((string)$_POST['porcao'], 0, 40)); $kcal = max(1, min(5000, (int)$_POST['kcal']));
      $ordem = (int)$_POST['ordem']; $ativo = isset($_POST['ativo']) ? 1 : 0;
      if ($nome === '') { $msg = 'Informe o nome.'; }
      else {
        if ($id) db()->prepare("UPDATE lanches SET nome=?, grupo=?, porcao=?, kcal=?, ordem=?, ativo=? WHERE id=?")->execute([$nome, $grupo ?: null, $porcao ?: null, $kcal, $ordem, $ativo, $id]);
        else { db()->prepare("INSERT INTO lanches (nome, grupo, porcao, kcal, ordem, ativo) VALUES (?,?,?,?,?,?)")->execute([$nome, $grupo ?: null, $porcao ?: null, $kcal, $ordem, $ativo]); $id = (int)db()->lastInsertId(); }
        $f = $_FILES['icone'] ?? null;
        if ($f && $f['error'] === UPLOAD_ERR_OK) {
          $info = @getimagesize($f['tmp_name']);
          if ($f['size'] > 2 * 1024 * 1024 || !$info || $info[2] !== IMAGETYPE_PNG) { $msg = 'Ícone precisa ser PNG de até 2 MB. Os outros dados foram salvos.'; }
          else {
            $arq = 'lanche-' . $id . '-' . substr(bin2hex(random_bytes(4)), 0, 8) . '.png';
            if (move_uploaded_file($f['tmp_name'], __DIR__ . '/icones/' . $arq)) db()->prepare("UPDATE lanches SET icone=? WHERE id=?")->execute([$arq, $id]);
          }
        }
        if ($msg === '') $msg = 'Salvo.';
      }
    }
  }
  $lista = db()->query("SELECT * FROM lanches ORDER BY ordem, id")->fetchAll();
  $editar = null;
  if (isset($_GET['editar'])) foreach ($lista as $l) if ((int)$l['id'] === (int)$_GET['editar']) $editar = $l;
}
?><!doctype html><html lang="pt-BR"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1"><meta name="robots" content="noindex">
<title>ME MIMEI — cardápio</title>
<style>
:root{--bg:#141414;--card:#232325;--txt:#f2f2f2;--txt2:#a3a3a8;--amb:#f5c23b;--lin:rgba(255,255,255,.08)}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--txt);font:15px/1.5 -apple-system,"Segoe UI",Roboto,Arial,sans-serif;padding:16px}
.w{max-width:760px;margin:0 auto}h1{color:var(--amb);font-size:22px;margin:6px 0 14px;display:flex;justify-content:space-between;align-items:center}
h1 a{font-size:14px;color:var(--txt2)}.card{background:var(--card);border-radius:14px;padding:14px 16px;margin-bottom:12px}
label{display:block;font-size:13px;color:var(--txt2);margin:8px 0 4px}input{width:100%;background:#111;border:1px solid #3a3a3d;color:var(--txt);border-radius:10px;padding:10px;font-size:16px}
.g{display:grid;grid-template-columns:1fr 1fr;gap:0 12px}@media(max-width:520px){.g{grid-template-columns:1fr}}
button,.bt{background:var(--amb);color:#1d1606;border:0;border-radius:10px;padding:0 16px;font-weight:700;min-height:44px;font-size:15px;cursor:pointer;text-decoration:none;display:inline-flex;align-items:center}
.sec{background:#3a3a3d;color:var(--txt)}.msg{color:var(--amb);margin:0 0 10px}
.item{display:flex;align-items:center;gap:12px;padding:8px 0;border-top:1px solid var(--lin)}.item img{width:44px;height:44px;object-fit:contain}
.item div{flex:1;min-width:0}.item small{color:var(--txt2);display:block}.off{opacity:.45}.item a{color:var(--amb);font-weight:600}
.chk{display:flex;gap:8px;align-items:center;margin-top:12px}.chk input{width:auto}
</style></head><body><div class="w">
<?php if ($tela === 'login'): ?>
<h1>ME MIMEI</h1>
<div class="card"><form method="post"><label for="s">Senha do painel</label><input id="s" type="password" name="senha" autocomplete="current-password" required>
<?php if ($msg): ?><p class="msg"><?= $h($msg) ?></p><?php endif; ?><p><button>Entrar</button></p></form></div>
<?php else: ?>
<h1>ME MIMEI · cardápio <a href="?sair">Sair</a></h1>
<?php if ($msg): ?><p class="msg"><?= $h($msg) ?></p><?php endif; ?>
<div class="card"><form method="post" enctype="multipart/form-data">
<input type="hidden" name="csrf" value="<?= $h($_SESSION['csrf']) ?>"><input type="hidden" name="acao" value="salvar"><input type="hidden" name="id" value="<?= (int)($editar['id'] ?? 0) ?>">
<b><?= $editar ? 'Editar lanche' : 'Novo lanche' ?></b>
<div class="g">
<div><label>Nome</label><input name="nome" maxlength="40" required value="<?= $h($editar['nome'] ?? '') ?>" placeholder="Coxinha de frango"></div>
<div><label>Grupo (sabores)</label><input name="grupo" maxlength="40" value="<?= $h($editar['grupo'] ?? '') ?>" placeholder="Coxinha"></div>
<div><label>Porção</label><input name="porcao" maxlength="40" value="<?= $h($editar['porcao'] ?? '') ?>" placeholder="1 unidade"></div>
<div><label>Calorias (kcal)</label><input name="kcal" type="number" min="1" max="5000" required value="<?= $h($editar['kcal'] ?? '') ?>"></div>
<div><label>Ordem</label><input name="ordem" type="number" value="<?= $h($editar['ordem'] ?? count($lista)) ?>"></div>
<div><label>Ícone (PNG, fundo transparente)</label><input name="icone" type="file" accept="image/png"></div>
</div>
<label class="chk"><input type="checkbox" name="ativo" <?= ($editar['ativo'] ?? 1) ? 'checked' : '' ?>> Aparece no relógio</label>
<p style="display:flex;gap:8px;margin-bottom:0"><button>Salvar</button><?php if ($editar): ?><a class="bt sec" href="admin.php">Cancelar</a><?php endif; ?></p>
</form></div>
<div class="card"><b><?= count($lista) ?> lanches</b>
<?php foreach ($lista as $l): ?>
<div class="item <?= $l['ativo'] ? '' : 'off' ?>">
<?php if ($l['icone']): ?><img src="icones/<?= $h(rawurlencode($l['icone'])) ?>" alt=""><?php else: ?><span style="width:44px"></span><?php endif; ?>
<div><?= $h($l['nome']) ?><small><?= (int)$l['kcal'] ?> kcal<?= $l['porcao'] ? ' · ' . $h($l['porcao']) : '' ?><?= $l['grupo'] ? ' · grupo ' . $h($l['grupo']) : '' ?></small></div>
<a href="?editar=<?= (int)$l['id'] ?>">Editar</a>
<form method="post" onsubmit="return confirm('Apagar <?= $h(addslashes($l['nome'])) ?>?')"><input type="hidden" name="csrf" value="<?= $h($_SESSION['csrf']) ?>"><input type="hidden" name="acao" value="apagar"><input type="hidden" name="id" value="<?= (int)$l['id'] ?>"><button class="sec" aria-label="Apagar">✕</button></form>
</div>
<?php endforeach; ?></div>
<?php endif; ?>
</div></body></html>
