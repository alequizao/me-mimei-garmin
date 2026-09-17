/*
 * ME MIMEI (Connect IQ) · Desenvolvido por Alequizao <alequizao.dev@gmail.com>
 * https://github.com/alequizao · © 2026 Alequizao
 *
 * Mostra quantos lanches "cabem" nas calorias ativas do dia (inspirado no CheersCore).
 * A lista de lanches, porções, calorias e ícones vem do servidor (pasta servidor/ deste projeto):
 * mudou no painel, o relógio atualiza ao abrir, sem reinstalar.
 *
 * 1.13.0: funciona sem internet (registros ficam numa fila e são enviados depois), tela "Hoje" com o que foi
 * comido, ordem da lista (cardápio / cabem primeiro / mais comidos), resumo no glance, aviso em segundo plano
 * quando um lanche passa a caber, código para ver o histórico na web (servidor/meu.php) e textos em inglês.
 *
 * 1.14.0: o cardápio completo (100 lanches: nomes, grupos, porções, calorias e ícones) vem dentro do app.
 * Abre pronto e com imagens mesmo sem internet; do site só é baixado o que mudar depois da versão.
 */
import Toybox.ActivityMonitor;
import Toybox.Application;
import Toybox.Background;
import Toybox.Communications;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.System;
import Toybox.Time;
import Toybox.Time.Gregorian;
import Toybox.Timer;
import Toybox.UserProfile;
import Toybox.WatchUi;

module Mimei {
    // endereço do SEU servidor (pasta servidor/). Troque antes de compilar.
    const URL = "https://seu-dominio.com/me-mimei/api.php";
    const SITE_HISTORICO = "seu-dominio.com/me-mimei/meu.php";
    const VERSAO = "1.14.0";

    function pedir(dados, cb) {
        dados["aparelho"] = System.getDeviceSettings().uniqueIdentifier; // sem conta: o relógio é identificado pelo aparelho
        dados["versao"] = VERSAO;
        // dados do relógio (sem nada pessoal): modelo, idioma, firmware e fuso — usados no aviso de relógio novo
        var ds = System.getDeviceSettings();
        if ((ds has :partNumber) && ds.partNumber != null) { dados["modelo"] = ds.partNumber; }
        if ((ds has :firmwareVersion) && ds.firmwareVersion != null) { dados["fw"] = ds.firmwareVersion[0] + "." + ds.firmwareVersion[1]; }
        dados["idioma"] = WatchUi.loadResource(Rez.Strings.idiomaNome);
        dados["fuso"] = System.getClockTime().timeZoneOffset;
        var fila = pendentes();
        if (fila.size() > 0) { dados["pendentes"] = fila; }
        Communications.makeWebRequest(URL, dados, {
            :method => Communications.HTTP_REQUEST_METHOD_POST,
            :headers => { "Content-Type" => Communications.REQUEST_CONTENT_TYPE_JSON },
            :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
        }, cb);
    }
}

(:background)
class MeMimeiApp extends Application.AppBase {
    function initialize() { AppBase.initialize(); }
    function onStart(state) { }
    function onStop(state) { }
    function getInitialView() { agendarAvisos(); return abrirPrincipal(); }
    (:glance)
    function getGlanceView() { return [new MimeiGlance()]; }
    function getServiceDelegate() { return [new MimeiServico()]; }
    function onBackgroundData(data) {
        if (data != null && data instanceof Lang.Dictionary && data["avisado"] != null) { Application.Storage.setValue("avisado", data["avisado"]); }
    }
    function onSettingsChanged() { agendarAvisos(); WatchUi.requestUpdate(); }
}

/* textos traduzidos (resources = português, resources-eng = inglês) */
(:glance)
function tr(id) { return WatchUi.loadResource(id); }

// ---------- estado ----------
var lanches = [];          // [{id, nome, grupo, sabor, porcao, kcal, icone}]
var icones = {};           // id -> bitmap baixado
var filaIcones = [];
var baixandoIcone = false;
var saldo = null;          // kcal disponíveis (ativas - já comidas)
var queimado = null;
var comido = 0;
var hojeLista = [];        // consumo de hoje confirmado pelo servidor [{id, nome, qtd, kcal}]
var uso = {};              // lanche_id -> vezes comido (60 dias), para "Mais comidos"
var sel = 0;               // índice em entradas
var entradas = [];         // [{:grupo => String|null, :itens => [índices em lanches]}]
var lancheMenu = null;     // lanche escolhido no menu de quantidade
var tamIcone = null;       // calculado pela tela; os ícones são pedidos nesse tamanho
var estado = "";
var aguardando = false;
var timerAtualiza = null;
var contador = 0;
var embCache = [];
var embutidos = null;       // lanche id -> [índice do ícone, arquivo do ícone] do cardápio que vem no app

/* ---------- data, calorias e fila (também usados no glance e no aviso em segundo plano) ---------- */
(:background :glance)
function hojeTxt() {
    var g = Gregorian.info(Time.now(), Time.FORMAT_SHORT);
    return g.year.format("%04d") + "-" + g.month.format("%02d") + "-" + g.day.format("%02d");
}

/* calorias ativas calculadas no próprio relógio: total do dia - metabolismo basal proporcional à hora */
(:background :glance)
function kcalAtivasRelogio() {
    try {
        var info = ActivityMonitor.getInfo();
        if (info == null || info.calories == null) { return null; }
        var p = UserProfile.getProfile();
        if (p == null || p.weight == null || p.height == null || p.birthYear == null) { return null; }
        var agora = Gregorian.info(Time.now(), Time.FORMAT_SHORT);
        var idade = agora.year - p.birthYear;
        var tmb = 10.0 * (p.weight / 1000.0) + 6.25 * p.height - 5.0 * idade + (p.gender == UserProfile.GENDER_MALE ? 5 : -161);
        var fracao = (agora.hour * 60 + agora.min) / 1440.0;
        var ativas = info.calories - tmb * fracao;
        return ativas > 0 ? ativas.toNumber() : 0;
    } catch (e) { return null; }
}

(:background :glance)
function pendentes() {
    var p = Application.Storage.getValue("pend");
    return (p != null && p instanceof Lang.Array) ? p : [];
}

/* [queimado, comido, saldo] de hoje: servidor (se o resumo guardado é de hoje) + fila ainda não enviada */
(:background :glance)
function contasHoje() {
    var hoje = hojeTxt();
    var r = Application.Storage.getValue("resumo");
    var mesmoDia = r != null && r instanceof Lang.Dictionary && r["dia"] != null && r["dia"].equals(hoje);
    var comidoServ = (mesmoDia && r["comido"] != null) ? r["comido"] : 0;
    var fila = pendentes(), kPend = 0;
    for (var i = 0; i < fila.size(); i++) {
        if (fila[i]["dia"] != null && fila[i]["dia"].equals(hoje) && fila[i]["kcal"] != null) { kPend += fila[i]["kcal"]; }
    }
    var q = kcalAtivasRelogio();
    if (q == null && mesmoDia) { q = r["queimado"]; }
    var c = comidoServ + kPend;
    var s = null;
    if (q != null) { s = q - c; if (s < 0) { s = 0; } }
    return [q, c, s];
}

(:glance)
function formatar(n) {
    if (n == null) { return "--"; }
    var v = n.toFloat();
    var inteiro = v.toNumber();
    var s = (v - inteiro < 0.05) ? inteiro.format("%d") : v.format("%.1f");
    var i = s.find(".");
    return i == null ? s : s.substring(0, i) + "," + s.substring(i + 1, s.length());
}

function recalcular() {
    var c = contasHoje();
    $.queimado = c[0]; $.comido = c[1]; $.saldo = c[2];
    var alvo = alvoAviso();
    if (alvo != null) { Application.Storage.setValue("alvo", alvo); }
    Application.Storage.setValue("avisoTxt", tr(Rez.Strings.jaCabe));
}

function podeLocal(l) {
    if ($.saldo == null || l["kcal"] == null || l["kcal"] <= 0) { return 0; }
    return Math.floor($.saldo * 10.0 / l["kcal"]) / 10.0;
}

function carregarGuardados() {
    var g = Application.Storage.getValue("lanches");
    if (g == null) { g = cardapioEmbutido(); }
    if (g != null) { $.lanches = g; }
    var h = Application.Storage.getValue("hoje");
    var r = Application.Storage.getValue("resumo");
    $.hojeLista = (h != null && r != null && r["dia"] != null && r["dia"].equals(hojeTxt())) ? h : [];
    var u = Application.Storage.getValue("uso");
    $.uso = u != null ? u : {};
    montarEntradas();
}

/* lanche usado no aviso: o mais comido; sem histórico, o primeiro do cardápio */
function alvoAviso() {
    if ($.lanches.size() == 0) { return null; }
    var melhor = $.lanches[0], n = -1;
    for (var i = 0; i < $.lanches.size(); i++) {
        var k = $.uso[$.lanches[i]["id"].toString()];
        if (k != null && k > n) { n = k; melhor = $.lanches[i]; }
    }
    return { "nome" => melhor["nome"], "kcal" => melhor["kcal"] };
}

/* ---------- aviso em segundo plano ---------- */
function agendarAvisos() {
    if (!(Toybox has :Background)) { return; }
    var ligado = true;
    try { ligado = Application.Properties.getValue("avisos"); } catch (e) { ligado = true; }
    try {
        if (ligado == false) { Background.deleteTemporalEvent(); }
        else { Background.registerForTemporalEvent(new Time.Duration(30 * 60)); }
    } catch (e) { }
}

(:background)
class MimeiServico extends System.ServiceDelegate {
    function initialize() { ServiceDelegate.initialize(); }
    function onTemporalEvent() {
        var saida = null;
        try {
            var alvo = Application.Storage.getValue("alvo");
            var c = contasHoje();
            if (alvo != null && alvo["kcal"] != null && alvo["kcal"] > 0 && c[2] != null) {
                var cabe = (c[2] / alvo["kcal"]).toNumber();
                var hoje = hojeTxt();
                var av = Application.Storage.getValue("avisado");
                var jaAvisou = av != null && av["dia"] != null && av["dia"].equals(hoje) && av["n"] != null && av["n"] >= cabe;
                if (cabe >= 1 && !jaAvisou) {
                    var txt = Application.Storage.getValue("avisoTxt");
                    Background.requestApplicationWake((txt == null ? "Já cabe 1" : txt) + " " + alvo["nome"] + "!");
                    saida = { "avisado" => { "dia" => hoje, "n" => cabe } };
                }
            }
        } catch (e) { saida = null; }
        Background.exit(saida);
    }
}

/* ---------- glance (resumo na lista de widgets) ---------- */
(:glance)
class MimeiGlance extends WatchUi.GlanceView {
    function initialize() { GlanceView.initialize(); }
    function onUpdate(dc) {
        var c = contasHoje();
        var h = dc.getHeight(), fT = Graphics.FONT_XTINY, fh = dc.getFontHeight(fT);
        dc.setColor(0xF5C23B, Graphics.COLOR_TRANSPARENT);
        dc.drawText(0, h / 2 - fh, fT, "ME MIMEI", Graphics.TEXT_JUSTIFY_LEFT);
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        var t = (c[2] == null ? "--" : c[2].format("%d")) + " " + tr(Rez.Strings.glanceLivres);
        var alvo = Application.Storage.getValue("alvo");
        if (c[2] != null && alvo != null && alvo["kcal"] != null && alvo["kcal"] > 0) {
            var t2 = t + " · " + formatar(Math.floor(c[2] * 10.0 / alvo["kcal"]) / 10.0) + "x " + alvo["nome"];
            if (dc.getTextWidthInPixels(t2, fT) <= dc.getWidth()) { t = t2; }
        }
        dc.drawText(0, h / 2, fT, t, Graphics.TEXT_JUSTIFY_LEFT);
    }
}

/* agrupa a lista plana: cada grupo vira uma entrada (na posição do 1º sabor); grupo null = entrada própria.
   Depois ordena conforme a preferência (0 cardápio, 1 cabem primeiro, 2 mais comidos) — ordenação estável. */
function montarEntradas() {
    var ent = [], pos = {};
    for (var i = 0; i < $.lanches.size(); i++) {
        var g = $.lanches[i]["grupo"];
        if (g != null && !(g instanceof Lang.String)) { g = g.toString(); }
        if (g != null && g.length() == 0) { g = null; }
        if (g != null && pos.hasKey(g)) { ent[pos[g]][:itens].add(i); continue; }
        if (g != null) { pos.put(g, ent.size()); }
        ent.add({ :grupo => g, :itens => [i] });
    }
    var modo = Application.Storage.getValue("ordem");
    if (modo == 1 || modo == 2) {
        var chaves = new [ent.size()];
        for (var i = 0; i < ent.size(); i++) {
            if (modo == 1) { chaves[i] = podeLocal(lancheDaEntrada(ent[i])) >= 1 ? 1 : 0; }
            else {
                var s = 0;
                for (var k = 0; k < ent[i][:itens].size(); k++) {
                    var u = $.uso[$.lanches[ent[i][:itens][k]]["id"].toString()];
                    if (u != null) { s += u; }
                }
                chaves[i] = s;
            }
        }
        for (var i = 1; i < ent.size(); i++) {
            var e = ent[i], c = chaves[i], j = i - 1;
            while (j >= 0 && chaves[j] < c) { ent[j + 1] = ent[j]; chaves[j + 1] = chaves[j]; j--; }
            ent[j + 1] = e; chaves[j + 1] = c;
        }
    }
    $.entradas = ent;
    if ($.sel >= ent.size()) { $.sel = 0; }
}

/* lanche mostrado pela entrada: último sabor escolhido do grupo, senão o primeiro */
function lancheDaEntrada(e) {
    var itens = e[:itens];
    if (e[:grupo] != null) {
        var ult = Application.Storage.getValue("sabor:" + e[:grupo]);
        if (ult != null) {
            for (var i = 0; i < itens.size(); i++) {
                var id = $.lanches[itens[i]]["id"];
                if (id != null && id.toString().equals(ult.toString())) { return $.lanches[itens[i]]; }
            }
        }
    }
    return $.lanches[itens[0]];
}

function atualizar(dados) {
    if ($.aguardando) { return; }
    $.aguardando = true;
    var k = kcalAtivasRelogio();
    if (k != null) { dados["kcal"] = k; }
    Mimei.pedir(dados, new Method($, :recebido));
}

/* registra na fila local na hora (funciona sem internet) e tenta enviar */
function registrar(l, qtd) {
    $.contador += 1;
    var id = System.getDeviceSettings().uniqueIdentifier;
    var chave = (id != null && id.length() >= 8 ? id.substring(0, 8) : "relogio") + "-" + Time.now().value() + "-" + $.contador;
    var fila = pendentes();
    fila.add({ "lanche" => l["id"], "qtd" => qtd, "kcal" => (l["kcal"] * qtd).toNumber(), "nome" => l["nome"], "chave" => chave, "dia" => hojeTxt() });
    Application.Storage.setValue("pend", fila);
    recalcular();
    $.estado = tr(Rez.Strings.atualizando);
    WatchUi.requestUpdate();
    atualizar({ "acao" => "lanches" });
}

function recebido(code, data) {
    $.aguardando = false;
    if (data != null && data["erro"] != null) { $.estado = data["erro"]; WatchUi.requestUpdate(); return; }
    if (code == 403) { $.estado = tr(Rez.Strings.semAcesso); WatchUi.requestUpdate(); return; }
    if (code != 200 || data == null || data["lanches"] == null) {
        $.estado = pendentes().size() > 0 ? tr(Rez.Strings.salvoOff) : tr(Rez.Strings.semConexao) + " (" + code + ")";
        recalcular();
        WatchUi.requestUpdate(); return;
    }
    // tira da fila o que o servidor confirmou
    var rec = data["recebidas"];
    if (rec != null && rec.size() > 0) {
        var fila = pendentes(), resto = [];
        for (var i = 0; i < fila.size(); i++) { if (rec.indexOf(fila[i]["chave"]) < 0) { resto.add(fila[i]); } }
        Application.Storage.setValue("pend", resto);
    }
    var r = data["resumo"];
    if (r != null) {
        r["dia"] = data["dia"] != null ? data["dia"] : hojeTxt();
        r.remove("ultimo");
        Application.Storage.setValue("resumo", r);
    }
    var ls = data["lanches"];
    for (var i = 0; i < ls.size(); i++) { ls[i].remove("pode"); }
    $.lanches = ls;
    Application.Storage.setValue("lanches", ls);
    if (data["hoje"] != null) { $.hojeLista = data["hoje"]; Application.Storage.setValue("hoje", data["hoje"]); }
    if (data["uso"] != null && data["uso"] instanceof Lang.Dictionary) { $.uso = data["uso"]; Application.Storage.setValue("uso", data["uso"]); }
    if (data["codigo"] != null) { Application.Storage.setValue("codigo", data["codigo"]); }
    recalcular();
    montarEntradas();
    $.estado = "";
    $.filaIcones = [];
    for (var i = 0; i < $.lanches.size(); i++) {
        var l = $.lanches[i];
        var chave = l["id"] + ":" + l["icone"];
        if (l["icone"] != null && !$.icones.hasKey(chave) && !iconeIgualAoEmbutido(l)) { $.filaIcones.add(l); }
    }
    baixarProximoIcone();
    WatchUi.requestUpdate();
}

/* cardápio que vem compilado no app (resources/json/cardapio.json) */
function cardapioEmbutido() {
    try {
        var l = WatchUi.loadResource(Rez.JsonData.cardapio);
        mapaEmbutidos(l);
        return l;
    } catch (e) { return null; }
}

function mapaEmbutidos(lista) {
    $.embutidos = {};
    for (var i = 0; i < lista.size(); i++) {
        var e = lista[i];
        if (e["r"] != null) { $.embutidos.put(e["id"], [e["r"], e["f"]]); }
    }
}

/* ícone de dentro do app para o lanche (pelo id), carregado só quando aparece na tela */
function iconeEmbutido(l) {
    if (l == null || l["id"] == null) { return null; }
    if ($.embutidos == null) { cardapioEmbutido(); }
    if ($.embutidos == null) { return null; }
    var e = $.embutidos.get(l["id"]);
    if (e == null) { return null; }
    var chave = "emb:" + l["id"];
    var img = $.icones.get(chave);
    if (img == null) {
        var ids = [Rez.Drawables.l1, Rez.Drawables.l2, Rez.Drawables.l3, Rez.Drawables.l4, Rez.Drawables.l5, Rez.Drawables.l6, Rez.Drawables.l7, Rez.Drawables.l8, Rez.Drawables.l9, Rez.Drawables.l10, Rez.Drawables.l11, Rez.Drawables.l12, Rez.Drawables.l13, Rez.Drawables.l14, Rez.Drawables.l15, Rez.Drawables.l16, Rez.Drawables.l17, Rez.Drawables.l18, Rez.Drawables.l19, Rez.Drawables.l20, Rez.Drawables.l21, Rez.Drawables.l22, Rez.Drawables.l23, Rez.Drawables.l24, Rez.Drawables.l25, Rez.Drawables.l26, Rez.Drawables.l27, Rez.Drawables.l28, Rez.Drawables.l29, Rez.Drawables.l30, Rez.Drawables.l31, Rez.Drawables.l32, Rez.Drawables.l33, Rez.Drawables.l34, Rez.Drawables.l35, Rez.Drawables.l36, Rez.Drawables.l37, Rez.Drawables.l38, Rez.Drawables.l39, Rez.Drawables.l40, Rez.Drawables.l41, Rez.Drawables.l42, Rez.Drawables.l43, Rez.Drawables.l44, Rez.Drawables.l45, Rez.Drawables.l46, Rez.Drawables.l47, Rez.Drawables.l48, Rez.Drawables.l49, Rez.Drawables.l50, Rez.Drawables.l51, Rez.Drawables.l52, Rez.Drawables.l53, Rez.Drawables.l54, Rez.Drawables.l55, Rez.Drawables.l56, Rez.Drawables.l57, Rez.Drawables.l58, Rez.Drawables.l59, Rez.Drawables.l60, Rez.Drawables.l61, Rez.Drawables.l62, Rez.Drawables.l63, Rez.Drawables.l64, Rez.Drawables.l65, Rez.Drawables.l66, Rez.Drawables.l67, Rez.Drawables.l68, Rez.Drawables.l69, Rez.Drawables.l70, Rez.Drawables.l71, Rez.Drawables.l72, Rez.Drawables.l73, Rez.Drawables.l74, Rez.Drawables.l75, Rez.Drawables.l76, Rez.Drawables.l77, Rez.Drawables.l78, Rez.Drawables.l79, Rez.Drawables.l80, Rez.Drawables.l81, Rez.Drawables.l82, Rez.Drawables.l83, Rez.Drawables.l84, Rez.Drawables.l85, Rez.Drawables.l86, Rez.Drawables.l87, Rez.Drawables.l88, Rez.Drawables.l89, Rez.Drawables.l90, Rez.Drawables.l91, Rez.Drawables.l92, Rez.Drawables.l93, Rez.Drawables.l94, Rez.Drawables.l95, Rez.Drawables.l96, Rez.Drawables.l97, Rez.Drawables.l98, Rez.Drawables.l99, Rez.Drawables.l100];
        try { img = WatchUi.loadResource(ids[e[0]]); } catch (x) { return null; }
        $.icones.put(chave, img);
        // guarda no máximo 6 ícones de dentro do app na memória (relógios antigos têm pouca RAM)
        $.embCache.add(chave);
        if ($.embCache.size() > 6) { $.icones.remove($.embCache[0]); $.embCache = $.embCache.slice(1, null); }
    }
    return img;
}

/* o ícone do site é o mesmo que já veio no app? (mesmo arquivo) — então não precisa baixar */
function iconeIgualAoEmbutido(l) {
    if (l["icone"] == null || l["id"] == null) { return false; }
    if ($.embutidos == null) { cardapioEmbutido(); }
    if ($.embutidos == null) { return false; }
    var e = $.embutidos.get(l["id"]);
    return e != null && e[1] != null && l["icone"].toString().find(e[1]) != null;
}

/* ícones um de cada vez (o relógio limita pedidos simultâneos) */
function baixarProximoIcone() {
    if ($.baixandoIcone || $.filaIcones.size() == 0) { return; }
    $.baixandoIcone = true;
    var l = $.filaIcones[0];
    var tam = $.tamIcone != null ? $.tamIcone : (System.getDeviceSettings().screenWidth * 0.24).toNumber();
    Communications.makeImageRequest(l["icone"], null, { :maxWidth => tam, :maxHeight => tam }, new Method($, :iconeRecebido));
}

function iconeRecebido(code, img) {
    $.baixandoIcone = false;
    if ($.filaIcones.size() == 0) { return; }
    var l = $.filaIcones[0];
    $.filaIcones = $.filaIcones.slice(1, null);
    if (code == 200 && img != null) { $.icones.put(l["id"] + ":" + l["icone"], img); WatchUi.requestUpdate(); }
    baixarProximoIcone();
}

class MimeiView extends WatchUi.View {
    function initialize() { View.initialize(); }
    function onShow() {
        if ($.lanches.size() == 0) { carregarGuardados(); if ($.lanches.size() == 0) { $.estado = tr(Rez.Strings.atualizando); } }
        recalcular();
        atualizar({ "acao" => "lanches" });
        if ($.timerAtualiza == null) { $.timerAtualiza = new Timer.Timer(); }
        $.timerAtualiza.stop();
        $.timerAtualiza.start(new Method($, :atualizarTimer), 60000, true);
    }
    function onHide() { if ($.timerAtualiza != null) { $.timerAtualiza.stop(); } }

    // cor do anel: verde -> amarelo -> laranja -> vermelho conforme o quanto já foi comido
    function corDoAnel(t) {
        if (t < 0.33) { return 0x5EE08A; }
        if (t < 0.6) { return 0xF5C23B; }
        if (t < 0.85) { return 0xFB8C1E; }
        return 0xEF4B5B;
    }

    function onUpdate(dc) {
        var w = dc.getWidth(), h = dc.getHeight(), cx = w / 2, cy = h / 2;
        var redondo = System.getDeviceSettings().screenShape == System.SCREEN_SHAPE_ROUND;
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK); dc.clear();
        // telas grandes (ex.: Forerunner 165 AMOLED 390x390, Connect IQ 5.2): bordas suaves e elementos maiores
        if (dc has :setAntiAlias) { dc.setAntiAlias(true); }
        var telaGrande = w >= 360;

        // anel discreto: trilho cinza fino + arco âmbar só do que já foi comido
        var pct = 0.0;
        if ($.queimado != null && $.queimado > 0 && $.comido != null) { pct = $.comido.toFloat() / $.queimado; }
        if (pct > 1.0) { pct = 1.0; }
        if (redondo && (dc has :setPenWidth)) {
            var esp = (w * 0.012).toNumber(); if (esp < 2) { esp = 2; }
            var raio = w / 2 - esp - 1;
            dc.setPenWidth(esp);
            dc.setColor(0x26262A, Graphics.COLOR_TRANSPARENT);
            dc.drawCircle(cx, cy, raio);
            if (pct > 0.01) {
                dc.setColor(0xF5A623, Graphics.COLOR_TRANSPARENT);
                dc.drawArc(cx, cy, raio, Graphics.ARC_CLOCKWISE, 90, 90 - 360 * pct);
            }
            dc.setPenWidth(1);
        }

        var fT = Graphics.FONT_XTINY, hT = dc.getFontHeight(fT);
        var fNum = Graphics.FONT_LARGE, hNum = dc.getFontHeight(fNum);
        var fNome = Graphics.FONT_SMALL, hNome = dc.getFontHeight(fNome);
        if ($.entradas.size() == 0 && $.lanches.size() > 0) { montarEntradas(); }
        var n = $.entradas.size();
        var yIni = h * (redondo ? 0.07 : 0.03), yFim = h * (redondo ? 0.94 : 0.97);

        if (n == 0) {
            dc.setColor(0xF5C23B, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, cy - hT - hNome / 2, fT, "ME MIMEI", Graphics.TEXT_JUSTIFY_CENTER);
            dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
            texto(dc, cx, cy - hNome / 2, fNome, $.estado == "" ? tr(Rez.Strings.nenhum) : $.estado, redondo);
            return;
        }
        if ($.sel >= n) { $.sel = 0; }
        var ent = $.entradas[$.sel];
        var l = lancheDaEntrada(ent);
        var lIcone = $.lanches[ent[:itens][0]]; // ícone do primeiro sabor

        // itens empilhados; nada é abreviado: fonte diminui e, se preciso, o texto quebra em mais linhas
        var numTxt = formatar(podeLocal(l)) + "x";
        var kcalTxt = l["kcal"] == null ? "--" : l["kcal"].format("%d");
        var porcao = l["porcao"];
        var nomeEnt = l["nome"];
        if (ent[:grupo] != null) {
            var nSab = ent[:itens].size();
            nomeEnt = nSab > 1 ? plural(ent[:grupo].toString()) : ent[:grupo];
            porcao = nSab + " " + tr(nSab == 1 ? Rez.Strings.sabor : Rez.Strings.sabores);
        }
        var itens = [
            { :t => "ME MIMEI", :f => [fT], :cor => 0xF5C23B },
            { :t => ($.saldo == null ? "--" : $.saldo.format("%d")) + " " + tr(Rez.Strings.kcalLivres), :f => [fT], :cor => 0x9A9AA0 },
            { :bloco => true },
            { :t => nomeEnt, :f => telaGrande ? [Graphics.FONT_MEDIUM, Graphics.FONT_SMALL, Graphics.FONT_TINY, fT] : [Graphics.FONT_SMALL, Graphics.FONT_TINY, fT], :cor => 0xFFFFFF }
        ];
        if (porcao != null && porcao.length() > 0) { itens.add({ :t => porcao, :f => [fT], :cor => 0x9A9AA0 }); }
        itens.add({ :rodape => true, :t => n <= 9 ? "" : ($.sel + 1) + " / " + n, :f => [fT], :cor => 0x6A6A70 });

        var disponivel = yFim - yIni;
        var base = telaGrande ? 0.40 : 0.34;
        var tam = (w * base).toNumber();
        var larguras = new [itens.size()];
        for (var k = 0; k < itens.size(); k++) { larguras[k] = w * (redondo ? 0.78 : 0.92); }
        var medidas = new [itens.size()], alturas = new [itens.size()], ys = new [itens.size()];
        var espaco = 0.0;
        for (var passada = 0; passada < 2; passada++) {
            var somaTexto = 0;
            for (var k = 0; k < itens.size(); k++) {
                var it = itens[k];
                if (it[:bloco] == true) { continue; }
                if (it[:rodape] == true && n <= 9 && $.estado == "") { medidas[k] = null; alturas[k] = hT; somaTexto += hT; continue; }
                var txt = (it[:rodape] == true && $.estado != "") ? $.estado : it[:t];
                medidas[k] = medir(dc, txt, it[:f], larguras[k]);
                alturas[k] = dc.getFontHeight(medidas[k][0]) * medidas[k][1].size();
                somaTexto += alturas[k];
            }
            tam = (w * base).toNumber();
            if (tam > disponivel - somaTexto - 4 * (itens.size() + 1)) { tam = (disponivel - somaTexto - 4 * (itens.size() + 1)).toNumber(); }
            if (tam < 24) { tam = 24; }
            espaco = (disponivel - somaTexto - tam) / (itens.size() + 1).toFloat();
            if (espaco < 0) { espaco = 0; }
            var yy = yIni + espaco;
            for (var k = 0; k < itens.size(); k++) {
                var hk = itens[k][:bloco] == true ? tam : alturas[k];
                ys[k] = yy;
                larguras[k] = corda(yy, yy + hk, w, h, redondo);
                yy += hk + espaco;
            }
        }

        for (var k = 0; k < itens.size(); k++) {
            var it = itens[k], y = ys[k];
            if (it[:bloco] == true) {
                // [0,3x / cabem]  ÍCONE  [300 / kcal]: o ícone encolhe para os dois lados caberem inteiros
                var larg = corda(y, y + tam, w, h, redondo);
                var fontesLado = [Graphics.FONT_LARGE, Graphics.FONT_MEDIUM, Graphics.FONT_SMALL, Graphics.FONT_TINY, fT];
                var fLado = fT, precisa = 0;
                for (var q = 0; q < fontesLado.size(); q++) {
                    var larguraLado = maior([dc.getTextWidthInPixels(numTxt, fontesLado[q]), dc.getTextWidthInPixels(kcalTxt, fontesLado[q]), dc.getTextWidthInPixels(tr(Rez.Strings.cabem), fT), dc.getTextWidthInPixels("kcal", fT)]);
                    fLado = fontesLado[q]; precisa = larguraLado;
                    if (larguraLado <= (larg - tam) / 2 - 6) { break; }
                }
                var t2 = tam;
                if (precisa > (larg - t2) / 2 - 6) { t2 = (larg - 2 * precisa - 12).toNumber(); if (t2 < 16) { t2 = 16; } }
                $.tamIcone = t2;
                var img = $.icones.get(lIcone["id"] + ":" + lIcone["icone"]);
                if (img == null) { img = iconeEmbutido(lIcone); }   // ícone de dentro do app (sem internet ou igual ao do site)
                if (img != null) {
                    dc.drawBitmap(cx - img.getWidth() / 2, y + (tam - img.getHeight()) / 2, img);
                } else {
                    dc.setColor(0x2A2A2C, Graphics.COLOR_TRANSPARENT);
                    dc.fillCircle(cx, y + tam / 2, t2 / 2);
                }
                var hL = dc.getFontHeight(fLado);
                var yL = y + (tam - hL - hT) / 2;
                var xE = cx - t2 / 2 - 6 - precisa / 2, xD = cx + t2 / 2 + 6 + precisa / 2;
                dc.setColor(0xF5C23B, Graphics.COLOR_TRANSPARENT);
                dc.drawText(xE, yL, fLado, numTxt, Graphics.TEXT_JUSTIFY_CENTER);
                dc.setColor(0x9A9AA0, Graphics.COLOR_TRANSPARENT);
                dc.drawText(xE, yL + hL, fT, tr(Rez.Strings.cabem), Graphics.TEXT_JUSTIFY_CENTER);
                dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
                dc.drawText(xD, yL, fLado, kcalTxt, Graphics.TEXT_JUSTIFY_CENTER);
                dc.setColor(0x9A9AA0, Graphics.COLOR_TRANSPARENT);
                dc.drawText(xD, yL + hL, fT, "kcal", Graphics.TEXT_JUSTIFY_CENTER);
            } else if (medidas[k] == null) {
                var passo = (w * 0.035).toNumber(), xp = cx - (n - 1) * passo / 2, yp = y + hT / 2;
                for (var p = 0; p < n; p++) {
                    dc.setColor(p == $.sel ? 0xF5C23B : 0x4A4A50, Graphics.COLOR_TRANSPARENT);
                    dc.fillCircle(xp + p * passo, yp, p == $.sel ? 3 : 2);
                }
            } else {
                dc.setColor(it[:rodape] == true && $.estado != "" ? 0x9A9AA0 : it[:cor], Graphics.COLOR_TRANSPARENT);
                var f = medidas[k][0], linhas = medidas[k][1], hf = dc.getFontHeight(f);
                for (var li = 0; li < linhas.size(); li++) { dc.drawText(cx, y + li * hf, f, linhas[li], Graphics.TEXT_JUSTIFY_CENTER); }
            }
        }
    }
}

/* plural simples em portugues: Tapioca->Tapiocas, Cuscuz->Cuscuzes, Bolo->Bolos, Pastel->Pastéis, Pudim->Pudins */
function plural(s) {
    if (s == null) { return ""; }
    var n = s.length();
    if (n == 0) { return s; }
    var u = s.substring(n - 1, n).toLower();
    if (u.equals("s")) { return s; }                              // ja esta no plural
    if (u.equals("z") || u.equals("r")) { return s + "es"; }
    if (u.equals("m")) { return s.substring(0, n - 1) + "ns"; }
    if (n > 1 && s.substring(n - 2, n).toLower().equals("el")) { return s.substring(0, n - 2) + "éis"; }
    if (u.equals("l")) { return s.substring(0, n - 1) + "is"; }
    return s + "s";                                               // vogais e terminados em "ao"
}

/* maior valor de uma lista */
function maior(l) { var m = 0; for (var i = 0; i < l.size(); i++) { if (l[i] > m) { m = l[i]; } } return m; }

/* separa texto por um caractere */
function separar(t, sep) {
    var r = [];
    var i = t.find(sep);
    while (i != null) { r.add(t.substring(0, i)); t = t.substring(i + 1, t.length()); i = t.find(sep); }
    r.add(t);
    return r;
}

/* quebra o texto em linhas que caibam na largura (por palavra; palavra longa quebra por letra) — nunca abrevia */
function quebrar(dc, t, fonte, larg) {
    var palavras = separar(t, " ");
    var linhas = [], atual = "";
    for (var i = 0; i < palavras.size(); i++) {
        var p = palavras[i];
        var tentativa = atual.length() == 0 ? p : atual + " " + p;
        if (dc.getTextWidthInPixels(tentativa, fonte) <= larg) { atual = tentativa; continue; }
        if (atual.length() > 0) { linhas.add(atual); }
        while (p.length() > 1 && dc.getTextWidthInPixels(p, fonte) > larg) {
            var c = p.length() - 1;
            while (c > 1 && dc.getTextWidthInPixels(p.substring(0, c), fonte) > larg) { c -= 1; }
            linhas.add(p.substring(0, c));
            p = p.substring(c, p.length());
        }
        atual = p;
    }
    if (atual.length() > 0) { linhas.add(atual); }
    return linhas;
}

/* escolhe a maior fonte em que o texto cabe numa linha; se nenhuma, usa a menor e quebra em linhas */
function medir(dc, t, fontes, larg) {
    for (var i = 0; i < fontes.size(); i++) {
        if (dc.getTextWidthInPixels(t, fontes[i]) <= larg) { return [fontes[i], [t]]; }
    }
    var f = fontes[fontes.size() - 1];
    return [f, quebrar(dc, t, f, larg)];
}

/* largura útil da tela entre as alturas y1 e y2 (em tela redonda é a corda do círculo), com margem de 8% */
function corda(y1, y2, w, h, redondo) {
    if (!redondo) { return w * 0.92; }
    var r = w / 2.0, cy = h / 2.0;
    var d = (y1 - cy).abs() > (y2 - cy).abs() ? (y1 - cy).abs() : (y2 - cy).abs();
    if (d >= r) { return 0; }
    return 2 * Math.sqrt(r * r - d * d) * 0.92;
}

/* texto centralizado que nunca ultrapassa a borda nem é abreviado: quebra em linhas se precisar */
function texto(dc, cx, y, fonte, t, redondo) {
    var larg = corda(y, y + dc.getFontHeight(fonte), dc.getWidth(), dc.getHeight(), redondo);
    var linhas = quebrar(dc, t, fonte, larg), hf = dc.getFontHeight(fonte);
    for (var i = 0; i < linhas.size(); i++) { dc.drawText(cx, y + i * hf, fonte, linhas[i], Graphics.TEXT_JUSTIFY_CENTER); }
}

function atualizarTimer() { recalcular(); atualizar({ "acao" => "lanches" }); }

class MimeiDelegate extends WatchUi.BehaviorDelegate {
    function initialize() { BehaviorDelegate.initialize(); }
    function onNextPage() { var n = $.entradas.size(); if (n > 0) { $.sel = ($.sel + 1) % n; WatchUi.requestUpdate(); } return true; }
    function onPreviousPage() { var n = $.entradas.size(); if (n > 0) { $.sel = ($.sel - 1 + n) % n; WatchUi.requestUpdate(); } return true; }
    function onSwipe(ev) {
        var d = ev.getDirection();
        if (d == WatchUi.SWIPE_LEFT || d == WatchUi.SWIPE_UP) { return onNextPage(); }
        if (d == WatchUi.SWIPE_RIGHT || d == WatchUi.SWIPE_DOWN) { return onPreviousPage(); }
        return false;
    }
    function onSelect() { escolher(); return true; }
    function onMenu() { menuOpcoes(); return true; }
    function escolher() {
        if ($.lanches.size() == 0) { menuOpcoes(); return; }
        if ($.entradas.size() == 0) { montarEntradas(); }
        if ($.sel >= $.entradas.size()) { $.sel = 0; }
        var ent = $.entradas[$.sel];
        if (ent[:grupo] != null) {
            var ms = new WatchUi.Menu2({ :title => tr(Rez.Strings.escolhaSabor) });
            for (var i = 0; i < ent[:itens].size(); i++) {
                var ls = $.lanches[ent[:itens][i]];
                var sab = ls["sabor"] != null ? ls["sabor"].toString() : (ls["nome"] != null ? ls["nome"].toString() : "?");
                var sub = (ls["kcal"] == null ? "--" : ls["kcal"].format("%d")) + " kcal";
                if (ls["porcao"] != null && ls["porcao"].toString().length() > 0) { sub = sub + " · " + ls["porcao"]; }
                ms.addItem(new WatchUi.MenuItem(sab, sub, ent[:itens][i], null));
            }
            WatchUi.pushView(ms, new MimeiSaborDelegate(ent[:grupo]), WatchUi.SLIDE_UP);
            return;
        }
        menuQuantidade($.lanches[ent[:itens][0]]);
    }
}

/* menu de opções: Hoje, Desfazer, Ordem, Meu histórico, Atualizar, Sobre */
function menuOpcoes() {
    var m = new WatchUi.Menu2({ :title => tr(Rez.Strings.opcoes) });
    m.addItem(new WatchUi.MenuItem(tr(Rez.Strings.hoje), ($.comido == null ? 0 : $.comido) + " kcal", "hoje", null));
    var ult = ultimoRegistro();
    if (ult != null) { m.addItem(new WatchUi.MenuItem(tr(Rez.Strings.desfazer), ult[0], "desfazer", null)); }
    var modo = Application.Storage.getValue("ordem");
    var nomes = [tr(Rez.Strings.ordCardapio), tr(Rez.Strings.ordCabem), tr(Rez.Strings.ordUsados)];
    m.addItem(new WatchUi.MenuItem(tr(Rez.Strings.ordem), nomes[(modo == 1 || modo == 2) ? modo : 0], "ordem", null));
    var cod = Application.Storage.getValue("codigo");
    m.addItem(new WatchUi.MenuItem(tr(Rez.Strings.historico), cod == null ? Mimei.SITE_HISTORICO : cod, "historico", null));
    m.addItem(new WatchUi.MenuItem(tr(Rez.Strings.atualizar), "v" + Mimei.VERSAO, "atualizar", null));
    m.addItem(new WatchUi.MenuItem(tr(Rez.Strings.sobre), tr(Rez.Strings.desenvolvedor), "sobre", null));
    WatchUi.pushView(m, new MimeiMenuDelegate(), WatchUi.SLIDE_UP);
}

/* último registro de hoje: [texto, :fila|id do servidor] — a fila local vem primeiro (é mais recente) */
function ultimoRegistro() {
    var fila = pendentes();
    if (fila.size() > 0) { var p = fila[fila.size() - 1]; return [formatar(p["qtd"]) + "x " + p["nome"], :fila]; }
    if ($.hojeLista.size() > 0) { var h = $.hojeLista[0]; return [formatar(h["qtd"]) + "x " + h["nome"], h["id"]]; }
    return null;
}

/* apaga um registro: da fila local (chave) ou do servidor (id) */
function apagarRegistro(alvo) {
    if (alvo instanceof Lang.String) {
        var fila = pendentes(), resto = [];
        for (var i = 0; i < fila.size(); i++) { if (!fila[i]["chave"].equals(alvo)) { resto.add(fila[i]); } }
        Application.Storage.setValue("pend", resto);
        recalcular(); WatchUi.requestUpdate();
        return;
    }
    // some da lista na hora; o servidor confirma na resposta
    var resto = [], kc = 0;
    for (var i = 0; i < $.hojeLista.size(); i++) { if ($.hojeLista[i]["id"] != alvo) { resto.add($.hojeLista[i]); } else { kc = $.hojeLista[i]["kcal"]; } }
    $.hojeLista = resto;
    var r = Application.Storage.getValue("resumo");
    if (r != null && r["comido"] != null) { r["comido"] = r["comido"] - kc; Application.Storage.setValue("resumo", r); }
    recalcular();
    $.estado = tr(Rez.Strings.atualizando);
    WatchUi.requestUpdate();
    $.aguardando = false;
    atualizar({ "acao" => "apagar", "id" => alvo });
}

function menuHoje() {
    var m = new WatchUi.Menu2({ :title => tr(Rez.Strings.hoje) + " · " + ($.comido == null ? 0 : $.comido) + " kcal" });
    var fila = pendentes(), hoje = hojeTxt(), n = 0;
    for (var i = fila.size() - 1; i >= 0; i--) {
        if (fila[i]["dia"] == null || !fila[i]["dia"].equals(hoje)) { continue; }
        m.addItem(new WatchUi.MenuItem(formatar(fila[i]["qtd"]) + "x " + fila[i]["nome"], fila[i]["kcal"] + " kcal · " + tr(Rez.Strings.aguardando), fila[i]["chave"], null));
        n++;
    }
    for (var i = 0; i < $.hojeLista.size(); i++) {
        var h = $.hojeLista[i];
        m.addItem(new WatchUi.MenuItem(formatar(h["qtd"]) + "x " + h["nome"], h["kcal"] + " kcal", h["id"], null));
        n++;
    }
    if (n == 0) { m.addItem(new WatchUi.MenuItem(tr(Rez.Strings.nadaHoje), null, :nada, null)); }
    WatchUi.pushView(m, new MimeiHojeDelegate(), WatchUi.SLIDE_LEFT);
}

class MimeiHojeDelegate extends WatchUi.Menu2InputDelegate {
    function initialize() { Menu2InputDelegate.initialize(); }
    function onSelect(item) {
        var id = item.getId();
        if (id == :nada) { WatchUi.popView(WatchUi.SLIDE_RIGHT); return; }
        var m = new WatchUi.Menu2({ :title => item.getLabel() });
        m.addItem(new WatchUi.MenuItem(tr(Rez.Strings.apagar), item.getSubLabel(), id, null));
        m.addItem(new WatchUi.MenuItem(tr(Rez.Strings.cancelar), null, :cancelar, null));
        WatchUi.pushView(m, new MimeiApagarDelegate(), WatchUi.SLIDE_UP);
    }
}

class MimeiApagarDelegate extends WatchUi.Menu2InputDelegate {
    function initialize() { Menu2InputDelegate.initialize(); }
    function onSelect(item) {
        var id = item.getId();
        WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);   // confirmação
        if (id == :cancelar) { return; }
        WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);   // lista de hoje (reabre atualizada)
        apagarRegistro(id);
        menuHoje();
    }
}

function menuOrdem() {
    var m = new WatchUi.Menu2({ :title => tr(Rez.Strings.ordem) });
    m.addItem(new WatchUi.MenuItem(tr(Rez.Strings.ordCardapio), null, 0, null));
    m.addItem(new WatchUi.MenuItem(tr(Rez.Strings.ordCabem), null, 1, null));
    m.addItem(new WatchUi.MenuItem(tr(Rez.Strings.ordUsados), null, 2, null));
    WatchUi.pushView(m, new MimeiOrdemDelegate(), WatchUi.SLIDE_LEFT);
}

class MimeiOrdemDelegate extends WatchUi.Menu2InputDelegate {
    function initialize() { Menu2InputDelegate.initialize(); }
    function onSelect(item) {
        Application.Storage.setValue("ordem", item.getId());
        $.sel = 0;
        montarEntradas();
        WatchUi.popView(WatchUi.SLIDE_RIGHT);
        WatchUi.requestUpdate();
    }
}

/* menu de quantidade (Comi 1 / meia / 2) para um lanche */
function menuQuantidade(l) {
    $.lancheMenu = l;
    var kc = l["kcal"] == null ? 0 : l["kcal"];
    var m = new WatchUi.Menu2({ :title => l["nome"] });
    m.addItem(new WatchUi.MenuItem(tr(Rez.Strings.comi1), l["porcao"] == null ? (kc + " kcal") : l["porcao"], 1.0, null));
    m.addItem(new WatchUi.MenuItem(tr(Rez.Strings.comiMeia), (kc / 2) + " kcal", 0.5, null));
    m.addItem(new WatchUi.MenuItem(tr(Rez.Strings.comi2), (kc * 2) + " kcal", 2.0, null));
    m.addItem(new WatchUi.MenuItem(tr(Rez.Strings.maisOpcoes), null, "opcoes", null));
    WatchUi.pushView(m, new MimeiMenuDelegate(), WatchUi.SLIDE_UP);
}

class MimeiMenuDelegate extends WatchUi.Menu2InputDelegate {
    function initialize() { Menu2InputDelegate.initialize(); }
    function onSelect(item) {
        var id = item.getId();
        WatchUi.popView(WatchUi.SLIDE_DOWN);
        if (id instanceof Lang.String) {
            if (id.equals("opcoes")) { menuOpcoes(); return; }
            if (id.equals("hoje")) { menuHoje(); return; }
            if (id.equals("ordem")) { menuOrdem(); return; }
            if (id.equals("historico")) { abrirCodigo(); return; }
            if (id.equals("sobre")) { abrirSobre("ME MIMEI", Mimei.VERSAO); return; }
            if (id.equals("desfazer")) {
                var ult = ultimoRegistro();
                if (ult == null) { return; }
                if (ult[1] == :fila) { var f = pendentes(); apagarRegistro(f[f.size() - 1]["chave"]); }
                else { apagarRegistro(ult[1]); }
                return;
            }
            $.estado = tr(Rez.Strings.atualizando); $.aguardando = false; atualizar({ "acao" => "lanches" }); WatchUi.requestUpdate();
            return;
        }
        if ($.lancheMenu == null) { return; }
        registrar($.lancheMenu, id);
    }
}

class MimeiSaborDelegate extends WatchUi.Menu2InputDelegate {
    var grupo;
    function initialize(g) { Menu2InputDelegate.initialize(); grupo = g; }
    function onSelect(item) {
        var idx = item.getId();
        if (!(idx instanceof Lang.Number) || idx < 0 || idx >= $.lanches.size()) { WatchUi.popView(WatchUi.SLIDE_DOWN); return; }
        var l = $.lanches[idx];
        if (l["id"] != null) { Application.Storage.setValue("sabor:" + grupo, l["id"]); }
        WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);   // fecha o menu de sabores antes de abrir o de quantidade
        menuQuantidade(l);
        WatchUi.requestUpdate();
    }
    function onBack() { WatchUi.popView(WatchUi.SLIDE_DOWN); }
}

/* tela "Meu histórico": endereço e código de 8 letras */
function abrirCodigo() { WatchUi.pushView(new CodigoView(), new CodigoDelegate(), WatchUi.SLIDE_LEFT); }

class CodigoView extends WatchUi.View {
    function initialize() { View.initialize(); }
    function onUpdate(dc) {
        var w = dc.getWidth(), h = dc.getHeight(), cx = w / 2;
        var redondo = System.getDeviceSettings().screenShape == System.SCREEN_SHAPE_ROUND;
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK); dc.clear();
        if (dc has :setAntiAlias) { dc.setAntiAlias(true); }
        var cod = Application.Storage.getValue("codigo");
        var x = [Graphics.FONT_XTINY];
        var itens = [[tr(Rez.Strings.historico), [Graphics.FONT_SMALL, Graphics.FONT_TINY, Graphics.FONT_XTINY], 0xF5C23B]];
        if (cod == null) { itens.add([tr(Rez.Strings.semCodigo), x, 0x9A9AA0]); }
        else {
            itens.add([tr(Rez.Strings.histSite), x, 0x9A9AA0]);
            itens.add([Mimei.SITE_HISTORICO, x, 0x1FA3E3]);
            itens.add([tr(Rez.Strings.histDigite), x, 0x9A9AA0]);
            itens.add([cod, [Graphics.FONT_LARGE, Graphics.FONT_MEDIUM, Graphics.FONT_SMALL], Graphics.COLOR_WHITE]);
        }
        var yIni = h * (redondo ? 0.12 : 0.04), yFim = h * (redondo ? 0.88 : 0.96);
        var n = itens.size(), med = new [n], alt = new [n], ys = new [n];
        for (var i = 0; i < n; i++) { ys[i] = yIni; }
        for (var passada = 0; passada < 3; passada++) {
            var soma = 0;
            for (var i = 0; i < n; i++) {
                med[i] = sMedir(dc, itens[i][0], itens[i][1], ys[i], redondo);
                alt[i] = dc.getFontHeight(med[i][0]) * med[i][1].size();
                soma += alt[i];
            }
            var esp = (yFim - yIni - soma) / (n + 1);
            if (esp < 0) { esp = 0; }
            var y = yIni + esp;
            for (var i = 0; i < n; i++) { ys[i] = y; y += alt[i] + esp; }
        }
        for (var i = 0; i < n; i++) {
            dc.setColor(itens[i][2], Graphics.COLOR_TRANSPARENT);
            var fh = dc.getFontHeight(med[i][0]);
            for (var k = 0; k < med[i][1].size(); k++) { dc.drawText(cx, ys[i] + k * fh, med[i][0], med[i][1][k], Graphics.TEXT_JUSTIFY_CENTER); }
        }
    }
}

class CodigoDelegate extends WatchUi.BehaviorDelegate {
    function initialize() { BehaviorDelegate.initialize(); }
    function onBack() { WatchUi.popView(WatchUi.SLIDE_RIGHT); return true; }
    function onSelect() { WatchUi.popView(WatchUi.SLIDE_RIGHT); return true; }
}

function abrirPrincipal() { return [new MimeiView(), new MimeiDelegate()]; }
