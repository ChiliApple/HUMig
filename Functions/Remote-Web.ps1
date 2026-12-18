#Requires -Version 5.1
<#
.SYNOPSIS
    Handy-Fernbedienung: Webseite (PWA) - HTML, Design, Skript, Service Worker, Manifest.
.DESCRIPTION
    Get-HMRemoteWebFiles liefert alle Dateien fuer den Webserver (Pfad -> Typ + Bytes). Die Seite setzt Daten nur als
    Text ein (textContent), nie als HTML; Skript und Design kommen aus eigenen Dateien (strenge CSP ohne Inline-Code).
.NOTES
    Zielmaschine: der PC, auf dem HUMig laeuft. Wird in der Oberflaeche und im Webserver-Runspace geladen.
#>

$script:HMRemoteHtml = @'
<!doctype html>
<html lang="de">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="theme-color" content="#1e1e2e">
<meta name="color-scheme" content="dark">
<meta name="apple-mobile-web-app-capable" content="yes">
<meta name="mobile-web-app-capable" content="yes">
<meta name="apple-mobile-web-app-status-bar-style" content="black-translucent">
<meta name="apple-mobile-web-app-title" content="HUMig">
<meta name="referrer" content="no-referrer">
<link rel="manifest" href="/manifest.webmanifest">
<link rel="icon" href="/icon-192.png">
<link rel="apple-touch-icon" href="/icon-192.png">
<link rel="stylesheet" href="/app.css">
<title>HUMig</title>
<script src="/app.js" defer></script>
</head>
<body>
<header class="top">
  <img class="logo" src="/icon-192.png" alt="">
  <div class="ttl"><div class="name">HUMig</div><div class="sub" id="pcName">Fernbedienung</div></div>
  <span class="dot" id="conn" title="Verbindung"></span>
</header>
<div class="banner hidden" id="banner"></div>

<main>
  <!-- Koppeln -->
  <section class="view hidden" id="vPair">
    <div class="card hero">
      <h1>Mit HUMig koppeln</h1>
      <p class="muted">Code aus HUMig eingeben (Knopf <b>Handy</b> in der Statusleiste). Das Handy bleibt gekoppelt, bis du es in HUMig entfernst.</p>
      <label class="lbl" for="pCode">Kopplungscode</label>
      <input id="pCode" class="code" inputmode="numeric" autocomplete="one-time-code" maxlength="7" placeholder="000000">
      <label class="lbl" for="pName">Name dieses Geraets</label>
      <input id="pName" class="txt" maxlength="40" placeholder="Handy">
      <button class="btn primary wide" id="pBtn">Koppeln</button>
      <p class="err hidden" id="pErr"></p>
    </div>
    <div class="card">
      <div class="row between"><h2>Zertifikat</h2><span class="pill" id="certState">wird geprueft ...</span></div>
      <p class="muted">Damit die Verbindung ohne Warnung laeuft und HUMig als App auf den Startbildschirm kann, einmal das Zertifikat dieses PCs installieren.</p>
      <a class="btn wide" href="/ca.cer" download="HUMig-CA.cer">Zertifikat laden</a>
      <details><summary>Android</summary><ol>
        <li><b>Zertifikat laden</b> antippen.</li>
        <li>Einstellungen &rsaquo; Sicherheit &rsaquo; (Weitere Einstellungen &rsaquo;) Verschluesselung &amp; Anmeldedaten &rsaquo; <b>Zertifikat installieren</b> &rsaquo; <b>CA-Zertifikat</b> &rsaquo; Datei <i>HUMig-CA.cer</i> waehlen (Pfad je nach Hersteller etwas anders).</li>
        <li>Diese Seite neu laden, dann im Browser-Menue <b>App installieren</b> bzw. <b>Zum Startbildschirm</b>.</li>
      </ol></details>
      <details><summary>iPhone / iPad</summary><ol>
        <li>In <b>Safari</b> &rsaquo; <b>Zertifikat laden</b> &rsaquo; <i>Zulassen</i>.</li>
        <li>Einstellungen &rsaquo; <b>Profil geladen</b> &rsaquo; <i>Installieren</i>.</li>
        <li>Einstellungen &rsaquo; Allgemein &rsaquo; Info &rsaquo; <b>Zertifikatsvertrauenseinstellungen</b> &rsaquo; <i>HUMig Fernbedienung CA</i> einschalten.</li>
        <li>Seite neu laden, dann <b>Teilen</b> &rsaquo; <b>Zum Home-Bildschirm</b>. In der App den Code noch einmal eingeben.</li>
      </ol></details>
      <p class="muted small">Sicherheit: Nach dem Installieren in den Zertifikatsdetails am Handy den <b>SHA-256-Fingerabdruck</b> mit dem im HUMig-Fenster <b>Handy</b> am PC vergleichen. Stimmt er nicht, das Zertifikat sofort wieder entfernen.</p>
    </div>
  </section>

  <!-- Status -->
  <section class="view hidden" id="vStatus">
    <div class="row between"><h1>Status</h1><button class="btn small" id="sRefresh">Aktualisieren</button></div>
    <p class="muted small" id="sTime"></p>
    <div id="sBody"></div>
  </section>

  <!-- Vorgang -->
  <section class="view hidden" id="vJob">
    <div class="card job">
      <div class="ring">
        <svg viewBox="0 0 120 120" aria-hidden="true">
          <circle class="track" cx="60" cy="60" r="52"></circle>
          <circle class="bar" id="jBar" cx="60" cy="60" r="52"></circle>
        </svg>
        <div class="pct" id="jPct">-</div>
      </div>
      <div class="jinfo">
        <div class="jtitle" id="jTitle">Kein Vorgang</div>
        <div class="jtarget hidden" id="jTarget"></div>
        <div class="muted" id="jStatus"></div>
        <div class="muted small" id="jTime"></div>
        <div class="muted small" id="jBytes"></div>
      </div>
    </div>
    <button class="btn danger wide hidden" id="jCancel">Abbrechen</button>
    <div class="hidden" id="jSchedBox"><h2>Zeitplan jetzt starten</h2><p class="small hidden" id="jSchedMsg"></p><div id="jSched"></div></div>
    <div class="card mon hidden" id="jMon">
      <div class="mt"><div><div class="ml">KOPIEREN (Lesen / Schreiben)</div><div class="mv" id="mIo">-</div><div class="ms" id="mIoS"></div></div>
        <svg class="spark" viewBox="0 0 120 36" preserveAspectRatio="none" aria-hidden="true"><polyline class="rd" id="pRd"></polyline><polyline class="wr" id="pWr"></polyline></svg></div>
      <div class="mt"><div><div class="ml">CPU</div><div class="mv" id="mCpu">-</div><div class="ms" id="mCpuS"></div></div>
        <svg class="spark" viewBox="0 0 120 36" preserveAspectRatio="none" aria-hidden="true"><polyline class="cpu" id="pCpu"></polyline></svg></div>
      <div class="mt"><div><div class="ml">ARBEITSSPEICHER</div><div class="mv" id="mRam">-</div><div class="ms" id="mRamS"></div></div>
        <svg class="spark" viewBox="0 0 120 36" preserveAspectRatio="none" aria-hidden="true"><polyline class="ram" id="pRam"></polyline></svg></div>
    </div>
    <div class="hidden" id="jHistBox"><h2>Letzte Vorgaenge</h2><div id="jHist"></div></div>
    <div class="row between"><h2>Konsole</h2><label class="muted small"><input type="checkbox" id="jFollow" checked> mitlaufen</label></div>
    <div class="console" id="jCon"></div>
  </section>

  <!-- Mehr -->
  <section class="view hidden" id="vMore">
    <h1>Dieses Geraet</h1>
    <div class="card">
      <div class="kv"><span>Gekoppelt als</span><b id="mDev">-</b></div>
      <div class="kv"><span>PC</span><b id="mPc">-</b></div>
      <div class="kv"><span>HUMig</span><b id="mVer">-</b></div>
      <div class="kv"><span>Fernbedienung bis</span><b id="mUntil">-</b></div>
      <div class="kv"><span>Verbindung</span><b id="mCert">-</b></div>
    </div>
    <div class="card">
      <div class="kv"><span>Benachrichtigungen</span><b id="nState">-</b></div>
      <p class="muted small" id="nHint"></p>
      <button class="btn primary wide hidden" id="nBtn">Einschalten</button>
      <button class="btn wide hidden" id="nTest">Testmeldung senden</button>
      <p class="muted small hidden" id="nRes"></p>
    </div>
    <a class="btn wide" href="/ca.cer" download="HUMig-CA.cer">Zertifikat erneut laden</a>
    <button class="btn danger wide" id="mUnpair">Dieses Handy entkoppeln</button>
    <p class="muted small">Ansehen und Abbrechen laufender Vorgaenge. Daten bleiben im lokalen Netz (Push-Meldungen kommen ohne Inhalt), HUMig muss am PC offen sein.</p>
  </section>
</main>

<nav class="tabs hidden" id="tabs">
  <button data-tab="vStatus" class="on"><span class="ico">&#9673;</span>Status</button>
  <button data-tab="vJob"><span class="ico">&#9654;</span>Vorgang<span class="badge hidden" id="tJob"></span></button>
  <button data-tab="vMore"><span class="ico">&#8942;</span>Mehr</button>
</nav>

<div class="modal hidden" id="modal">
  <div class="mbox">
    <h2 id="mTitle">Abbrechen?</h2>
    <p id="mText"></p>
    <div class="row end"><button class="btn" id="mNo">Nein</button><button class="btn danger" id="mYes">Ja, abbrechen</button></div>
  </div>
</div>
</body>
</html>
'@

$script:HMRemoteCss = @'
:root{--bg:#1e1e2e;--mantle:#181825;--crust:#11111b;--s0:#313244;--s1:#45475a;--s2:#585b70;--tx:#cdd6f4;--sub:#a6adc8;--ov:#6c7086;
--blue:#89b4fa;--green:#a6e3a1;--peach:#fab387;--red:#f38ba8;--yellow:#f9e2af;--mauve:#cba6f7;--teal:#94e2d5;
--r:16px;--safe-b:env(safe-area-inset-bottom,0px);--safe-t:env(safe-area-inset-top,0px)}
*{box-sizing:border-box;-webkit-tap-highlight-color:transparent}
html,body{margin:0;background:var(--bg);color:var(--tx);font:16px/1.45 -apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,sans-serif}
body{min-height:100vh;padding-bottom:calc(76px + var(--safe-b))}
h1{font-size:22px;margin:6px 0 10px}h2{font-size:16px;margin:4px 0 8px}
.hidden{display:none!important}.muted{color:var(--sub)}.small{font-size:13px}
.top{position:sticky;top:0;z-index:5;display:flex;align-items:center;gap:12px;padding:calc(10px + var(--safe-t)) 16px 10px;
background:linear-gradient(180deg,var(--mantle),rgba(24,24,37,.92));backdrop-filter:blur(10px);border-bottom:1px solid var(--s0)}
.logo{width:38px;height:38px;border-radius:50%}
.ttl{flex:1;min-width:0}.name{font-weight:700;letter-spacing:.3px}.sub{color:var(--sub);font-size:13px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.dot{width:12px;height:12px;border-radius:50%;background:var(--ov);box-shadow:0 0 0 3px rgba(108,112,134,.25);transition:background .3s}
.dot.ok{background:var(--green);box-shadow:0 0 0 3px rgba(166,227,161,.25)}.dot.bad{background:var(--red);box-shadow:0 0 0 3px rgba(243,139,168,.25)}
.banner{margin:10px 16px 0;padding:10px 14px;border-radius:12px;background:rgba(243,139,168,.15);border:1px solid rgba(243,139,168,.4);color:var(--red);font-size:14px}
main{padding:8px 16px}
.view{animation:fade .25s ease}@keyframes fade{from{opacity:0;transform:translateY(6px)}to{opacity:1;transform:none}}
.card{background:var(--mantle);border:1px solid var(--s0);border-radius:var(--r);padding:14px 16px;margin:12px 0;box-shadow:0 6px 18px rgba(0,0,0,.25)}
.hero{background:radial-gradient(120% 140% at 0% 0%,rgba(137,180,250,.18),transparent 55%),var(--mantle)}
.row{display:flex;align-items:center;gap:10px}.between{justify-content:space-between}.end{justify-content:flex-end}
.lbl{display:block;font-size:13px;color:var(--sub);margin:12px 0 6px}
input.txt,input.code{width:100%;padding:12px 14px;border-radius:12px;border:1px solid var(--s1);background:var(--crust);color:var(--tx);font-size:17px;outline:none}
input.code{font-size:28px;letter-spacing:10px;text-align:center;font-variant-numeric:tabular-nums}
input:focus{border-color:var(--blue);box-shadow:0 0 0 3px rgba(137,180,250,.25)}
.btn{display:inline-flex;align-items:center;justify-content:center;gap:6px;padding:11px 16px;border-radius:12px;border:1px solid var(--s1);
background:var(--s0);color:var(--tx);font-size:15px;font-weight:600;text-decoration:none;cursor:pointer;transition:transform .08s,filter .2s}
.btn:active{transform:scale(.97)}.btn.small{padding:7px 12px;font-size:13px}.btn.wide{width:100%;margin-top:12px}
.btn.primary{background:linear-gradient(135deg,var(--blue),var(--mauve));color:var(--crust);border:0}
.btn.danger{background:rgba(243,139,168,.15);border-color:rgba(243,139,168,.5);color:var(--red)}
.btn[disabled]{opacity:.5}
.err{color:var(--red);margin:10px 0 0}
.pill{font-size:12px;padding:4px 10px;border-radius:99px;background:var(--s0);color:var(--sub)}
.pill.ok{background:rgba(166,227,161,.15);color:var(--green)}.pill.warn{background:rgba(250,179,135,.15);color:var(--peach)}
details{margin-top:12px;border-top:1px solid var(--s0);padding-top:8px}summary{cursor:pointer;font-weight:600;padding:6px 0}
ol{margin:6px 0 4px 18px;padding:0;color:var(--sub)}li{margin:6px 0}
.sec{margin:18px 0 6px;font-size:12px;letter-spacing:1.2px;color:var(--ov);font-weight:700;text-transform:uppercase}
.item{display:flex;gap:12px;align-items:flex-start;background:var(--mantle);border:1px solid var(--s0);border-radius:14px;padding:12px 14px;margin:8px 0}
.lv{flex:none;width:10px;height:10px;border-radius:50%;margin-top:7px;background:var(--ov)}
.lv.OK{background:var(--green)}.lv.Warning{background:var(--peach)}.lv.Error{background:var(--red)}.lv.Info{background:var(--blue)}
.item .t{font-weight:600}.item .s{color:var(--sub);font-size:13px;margin-top:2px;word-break:break-word}
.item.Error{border-color:rgba(243,139,168,.45);background:linear-gradient(90deg,rgba(243,139,168,.10),var(--mantle) 40%)}
.item.Warning{border-color:rgba(250,179,135,.35)}
.empty{color:var(--ov);font-size:14px;padding:6px 2px}
.job{display:flex;align-items:center;gap:18px}
.ring{position:relative;width:118px;height:118px;flex:none}.ring svg{width:100%;height:100%;transform:rotate(-90deg)}
.ring circle{fill:none;stroke-width:10}.ring .track{stroke:var(--s0)}
.ring .bar{stroke:var(--green);stroke-linecap:round;stroke-dasharray:326.7;stroke-dashoffset:326.7;transition:stroke-dashoffset .6s ease}

.pct{position:absolute;inset:0;display:flex;align-items:center;justify-content:center;font-size:24px;font-weight:700;font-variant-numeric:tabular-nums}
.mt{display:flex;align-items:center;gap:12px;padding:8px 0;border-bottom:1px solid var(--s0)}.mt:last-child{border:0}
.mt>div{flex:1;min-width:0}.ml{font-size:11px;font-weight:600;color:var(--sub);letter-spacing:.03em}
.mv{font-size:17px;font-weight:700;font-variant-numeric:tabular-nums;word-break:break-word}.ms{font-size:12px;color:var(--ov);word-break:break-word}
.spark{flex:none;width:120px;height:36px;background:var(--crust);border-radius:6px}.spark polyline{fill:none;stroke-width:1.5;vector-effect:non-scaling-stroke}
.spark .wr{stroke:var(--blue)}.spark .rd{stroke:var(--ov)}.spark .cpu{stroke:var(--green)}.spark .ram{stroke:var(--mauve)}
.item .s.ml{white-space:pre-line;font-weight:400;line-height:1.45}
.item .act{margin-top:8px}.btn.mini{padding:5px 12px;font-size:13px;border-radius:9px}
#jSchedMsg{margin:4px 0 8px}#jSchedMsg.ok{color:var(--green)}#jSchedMsg.bad{color:var(--red)}
.jinfo{min-width:0}.jtitle{font-size:18px;font-weight:700;word-break:break-word}.jtarget{font-size:15px;color:#89b4fa;word-break:break-word;margin:1px 0 2px}
.console{background:var(--crust);border:1px solid var(--s0);border-radius:14px;padding:10px 12px;height:46vh;overflow:auto;
font:12.5px/1.5 ui-monospace,SFMono-Regular,Menlo,Consolas,monospace;white-space:pre-wrap;word-break:break-word}
.console .ln{color:var(--tx)}.console .z{color:var(--ov);margin-right:6px}
.console .Success{color:var(--green)}.console .Warning{color:var(--peach)}.console .Error{color:var(--red)}.console .Debug{color:var(--ov)}.console .Header{color:var(--blue);font-weight:700}
.kv{display:flex;justify-content:space-between;gap:12px;padding:8px 0;border-bottom:1px solid var(--s0)}.kv:last-child{border:0}.kv span{color:var(--sub)}
.kv b{text-align:right;word-break:break-word}
.tabs{position:fixed;left:0;right:0;bottom:0;z-index:6;display:flex;padding:6px 8px calc(6px + var(--safe-b));
background:rgba(17,17,27,.92);backdrop-filter:blur(12px);border-top:1px solid var(--s0)}
.tabs button{flex:1;position:relative;display:flex;flex-direction:column;align-items:center;gap:2px;padding:8px 0;border:0;background:none;color:var(--ov);font-size:12px;font-weight:600;border-radius:12px}
.tabs button .ico{font-size:20px;line-height:1}.tabs button.on{color:var(--blue);background:rgba(137,180,250,.10)}
.badge{position:absolute;top:4px;right:calc(50% - 26px);min-width:9px;height:9px;border-radius:9px;background:var(--green);animation:pulse 1.4s infinite}
@keyframes pulse{0%{box-shadow:0 0 0 0 rgba(166,227,161,.6)}70%{box-shadow:0 0 0 8px rgba(166,227,161,0)}100%{box-shadow:0 0 0 0 rgba(166,227,161,0)}}
.modal{position:fixed;inset:0;z-index:10;background:rgba(17,17,27,.7);backdrop-filter:blur(4px);display:flex;align-items:flex-end;justify-content:center;padding:16px}
.mbox{width:100%;max-width:440px;background:var(--mantle);border:1px solid var(--s1);border-radius:20px;padding:18px;margin-bottom:var(--safe-b);animation:up .2s ease}
@keyframes up{from{transform:translateY(30px);opacity:0}to{transform:none;opacity:1}}
.mbox .row{margin-top:14px}.mbox .btn{flex:1}
@media (min-width:700px){main{max-width:720px;margin:0 auto}}
'@

$script:HMRemoteJs = @'
'use strict';
(function () {
  var $ = function (id) { return document.getElementById(id); };
  var S = { token: null, seq: 0, tab: 'vStatus', timer: null, busy: false, running: false, follow: true, lastOk: 0, secure: null, info: {} };
  try { S.token = localStorage.getItem('hm_token'); } catch (e) { S.token = null; }

  function el(tag, cls, text) { var e = document.createElement(tag); if (cls) { e.className = cls; } if (text !== undefined && text !== null) { e.textContent = String(text); } return e; }
  function clear(n) { while (n.firstChild) { n.removeChild(n.firstChild); } }
  function show(id, on) { $(id).classList.toggle('hidden', !on); }
  function banner(t) { var b = $('banner'); if (t) { b.textContent = t; b.classList.remove('hidden'); } else { b.classList.add('hidden'); } }
  function setConn(ok) { var d = $('conn'); d.classList.toggle('ok', ok === true); d.classList.toggle('bad', ok === false); }
  function lvl(l) { return ({ OK: 'OK', Warning: 'Warning', Error: 'Error', Info: 'Info' })[l] || 'Grey'; }
  function guessName() { var u = navigator.userAgent || ''; if (/iPhone/.test(u)) { return 'iPhone'; } if (/iPad/.test(u)) { return 'iPad'; } if (/Android/.test(u)) { return 'Android-Handy'; } return 'Handy'; }
  function fmtDur(s) { s = Math.max(0, s | 0); var h = Math.floor(s / 3600), m = Math.floor(s % 3600 / 60), x = s % 60; return (h ? h + ':' + String(m).padStart(2, '0') : String(m)) + ':' + String(x).padStart(2, '0'); }

  function api(method, path, body) {
    var o = { method: method, headers: {}, cache: 'no-store', credentials: 'omit' };
    if (S.token) { o.headers.Authorization = 'Bearer ' + S.token; }
    if (body !== undefined) { o.headers['Content-Type'] = 'application/json'; o.body = JSON.stringify(body); }
    return fetch(path, o).then(function (r) {
      return r.json().catch(function () { return {}; }).then(function (j) { j.__status = r.status; return j; });
    });
  }

  // --- Ansicht
  function setView(v) {
    ['vPair', 'vStatus', 'vJob', 'vMore'].forEach(function (x) { show(x, x === v); });
    show('tabs', v !== 'vPair');
    S.tab = v;
    Array.prototype.forEach.call(document.querySelectorAll('.tabs button'), function (b) { b.classList.toggle('on', b.getAttribute('data-tab') === v); });
    if (v === 'vJob' && S.follow) { var c = $('jCon'); c.scrollTop = c.scrollHeight; }
    if (v === 'vMore') { pushState(); }
    schedule(50);
  }
  function needPair(msg) {
    S.token = null; try { localStorage.removeItem('hm_token'); } catch (e) { }
    kv('readwrite', function (st) { st.clear(); }).catch(function () { });
    pushSub().then(function (s) { if (s) { s.unsubscribe(); } }).catch(function () { });
    clearTimeout(S.timer);
    setView('vPair');
    if (msg) { $('pErr').textContent = msg; show('pErr', true); }
  }

  // --- Koppeln
  function pair() {
    var code = ($('pCode').value || '').replace(/\D/g, '');
    if (code.length !== 6) { $('pErr').textContent = 'Bitte den 6-stelligen Code aus HUMig eingeben.'; show('pErr', true); return; }
    $('pBtn').disabled = true; show('pErr', false);
    api('POST', '/api/pair', { code: code, name: ($('pName').value || '').trim() || guessName() }).then(function (j) {
      $('pBtn').disabled = false;
      if (j.ok && j.token) {
        S.token = j.token; try { localStorage.setItem('hm_token', j.token); } catch (e) { }
        $('pCode').value = ''; S.seq = 0; clear($('jCon'));
        setView('vStatus'); poll();
      } else { $('pErr').textContent = j.error || 'Kopplung fehlgeschlagen.'; show('pErr', true); }
    }).catch(function () { $('pBtn').disabled = false; $('pErr').textContent = 'HUMig nicht erreichbar.'; show('pErr', true); });
  }

  // --- Daten holen
  function schedule(ms) {
    clearTimeout(S.timer);
    if (!S.token || document.hidden) { return; }
    S.timer = setTimeout(poll, ms);
  }
  function poll() {
    if (!S.token || S.busy) { return; }
    S.busy = true;
    api('GET', '/api/state?since=' + S.seq).then(function (j) {
      S.busy = false;
      if (j.__status === 401) { needPair('Dieses Handy ist nicht (mehr) gekoppelt - Code aus HUMig eingeben.'); return; }
      if (!j.ok) { setConn(false); banner(j.error || 'Fehler beim Lesen'); schedule(10000); return; }
      setConn(true); banner(''); S.lastOk = Date.now();
      render(j);
      schedule(S.running || S.tab === 'vJob' ? 1500 : 15000);
    }).catch(function () {
      S.busy = false; setConn(false);
      banner('Keine Verbindung zu HUMig - ist HUMig am PC offen und die Fernbedienung aktiv?');
      schedule(8000);
    });
  }

  // --- Anzeige
  function render(j) {
    S.info = j;
    $('pcName').textContent = (j.pc || '') + (j.version ? '  ·  v' + j.version : '');
    document.title = 'HUMig - ' + (j.pc || '');
    $('mDev').textContent = j.device || '-'; $('mPc').textContent = j.pc || '-'; $('mVer').textContent = j.version || '-';
    $('mUntil').textContent = j.until ? j.until + ' Uhr' : 'solange HUMig laeuft';
    renderStatus(j.status, j.extra);
    renderHist(j.hist);
    renderSched(j.sched, j.schedMsg);
    renderJob(j.job || {});
    var lines = j.lines || [];
    if (lines.length) {
      var c = $('jCon'), atEnd = c.scrollTop + c.clientHeight >= c.scrollHeight - 30;
      lines.forEach(function (l) {
        var d = el('div', 'ln ' + (l.l || ''));
        d.appendChild(el('span', 'z', l.z || '')); d.appendChild(document.createTextNode(l.t || ''));
        c.appendChild(d);
      });
      while (c.childNodes.length > 400) { c.removeChild(c.firstChild); }
      if (S.follow && (atEnd || S.tab !== 'vJob')) { c.scrollTop = c.scrollHeight; }
    }
    if (typeof j.seq === 'number') { S.seq = j.seq; }
  }
  function item(level, title, sub) {
    var d = el('div', 'item ' + lvl(level));
    d.appendChild(el('span', 'lv ' + lvl(level)));
    var b = el('div'); b.appendChild(el('div', 't', title)); if (sub) { b.appendChild(el('div', 's', sub)); }
    d.appendChild(b); return d;
  }
  // Karte mit mehreren Zeilen (Zeilen nur als Text)
  function card(level, title, lines) {
    var d = item(level, title, '');
    var s = el('div', 's ml', lines.filter(Boolean).join('\n'));
    d.lastChild.appendChild(s); return d;
  }
  function fmtSize(b) {
    b = Number(b) || 0; var u = ['B', 'KB', 'MB', 'GB', 'TB'], i = 0;
    while (b >= 1024 && i < u.length - 1) { b /= 1024; i++; }
    return (i ? b.toFixed(b >= 100 ? 0 : (b >= 10 ? 1 : 2)) : String(b)).replace('.', ',') + ' ' + u[i];
  }
  function fmtEta(s) { s = s | 0; if (s < 60) { return 'unter 1 min'; } var m = Math.round(s / 60); if (m < 60) { return 'ca. ' + m + ' min'; } return 'ca. ' + Math.floor(m / 60) + ' h ' + (m % 60) + ' min'; }
  function fmtAge(a) { return (a === null || a === undefined) ? 'nie' : (a <= 0 ? 'heute' : 'vor ' + a + ' T.'); }
  function sec(body, title) { body.appendChild(el('div', 'sec', title)); }
  function renderStatus(st, ex) {
    var body = $('sBody'); clear(body);
    if (!st) { body.appendChild(el('p', 'empty', 'Noch keine Daten - Aktualisieren tippen.')); return; }
    $('sTime').textContent = st.time ? 'Stand ' + st.time : '';
    sec(body, 'Wichtig');
    if ((st.warnings || []).length) { st.warnings.forEach(function (w) { body.appendChild(item(w.level, w.text, w.area)); }); }
    else { body.appendChild(item('OK', 'Alles in Ordnung', 'keine offenen Hinweise')); }
    sec(body, 'Backup-Zeitplaene');
    if ((st.schedules || []).length) {
      st.schedules.forEach(function (s) {
        var sub = [s.when, s.last ? 'zuletzt ' + s.last + ' ' + (s.result || '') : 'noch nie gelaufen', (s.age !== null && s.age !== undefined) ? 'Erfolg vor ' + s.age + ' Tag(en)' : '', s.next ? 'naechster ' + s.next : '', s.note].filter(Boolean).join(' · ');
        body.appendChild(item(s.level, s.name, sub));
      });
    } else { body.appendChild(el('p', 'empty', 'Kein Zeitplan angelegt')); }
    if ((st.server || []).length) {
      sec(body, 'Server-Backup');
      var xs = (ex && ex.sb) || [];
      st.server.forEach(function (s) {
        var x = xs.filter(function (y) { return y.name === s.name; })[0] || {};
        var conn = (x.conn || []).map(function (c) { return c.label + ' (' + c.drive + ') - ' + fmtSize(c.free) + ' frei von ' + fmtSize(c.size); });
        var dk = (s.disks || []).map(function (d) { return d.label + ': ' + (d.archive ? 'Archiv' : fmtAge(d.age)) + (d.health === 'Error' ? ' (defekt?)' : d.health === 'Warning' ? ' (pruefen)' : (d.health === 'OK' ? ' (Zustand gut)' : '')); });
        body.appendChild(card(s.level, s.name, [
          s.lastOk ? 'Zuletzt erfolgreich: ' + s.lastOk + (s.lastDisk ? ' auf ' + s.lastDisk : '') : 'Noch keine erfolgreiche Sicherung',
          xs.length ? (conn.length ? 'Angesteckt: ' + conn.join('; ') : 'Keine Platte des Profils angesteckt') : '',
          x.next ? 'Naechste laut Rotation: ' + x.next : '',
          s.archiveDue ? 'Archiv-Sicherung faellig' + ((x.archiveAge !== null && x.archiveAge !== undefined) ? ' (letzte vor ' + x.archiveAge + ' T.)' : '') : '',
          dk.length ? 'Platten: ' + dk.join(', ') : ''
        ]));
      });
    }
    sec(body, 'Letzte Backups');
    if ((st.backups || []).length) {
      st.backups.forEach(function (b) {
        var lv = b.level; if (lv === 'OK' && b.age > 30) { lv = 'Grey'; }
        var sub = [b.date ? b.date + (b.age !== null && b.age !== undefined ? ' (vor ' + b.age + ' T.)' : '') : '', b.status, b.mass ? 'MASSENLOESCHUNG' : ''].filter(Boolean).join(' · ');
        body.appendChild(item(lv, b.pc + ' \\ ' + b.user, sub));
      });
      if (st.backupsMore) { body.appendChild(el('p', 'empty', '... und ' + st.backupsMore + ' weitere')); }
    } else { body.appendChild(el('p', 'empty', 'Keine Backups im Backup-Ordner')); }
    var xa = (ex && ex.apps) || [];
    if (xa.length) {
      sec(body, 'App-Updates je PC');
      xa.forEach(function (a) {
        var lines = [];
        if (a.found !== undefined) { lines.push('Letzte Suche ' + (a.foundAt || '') + ': ' + a.found + ' Update(s) verfuegbar'); }
        if (a.sched) { lines.push('Zeitplan' + (a.sched.when ? ' ' + a.sched.when : '') + (a.sched.last ? ' · zuletzt ' + a.sched.last : '') + (a.sched.next ? ' · naechster ' + a.sched.next : '') + (a.sched.result ? '\n   ' + a.sched.result : '')); }
        if (a.ok || a.failed) { lines.push('7 Tage: ' + a.ok + ' aktualisiert' + (a.failed ? ', ' + a.failed + ' Fehler' : '')); }
        (a.fails || []).forEach(function (f) { lines.push('x ' + f.name + (f.text ? ' - ' + f.text : '') + (f.date ? ' (' + f.date + ')' : '')); });
        if (!lines.length) { lines.push('noch keine Daten'); }
        body.appendChild(card(a.failed ? 'Warning' : 'OK', a.pc, lines));
      });
    } else if ((st.apps || []).length) {
      sec(body, 'App-Updates (7 Tage)');
      st.apps.forEach(function (a) { body.appendChild(item(a.level, a.pc, a.ok + ' aktualisiert' + (a.failed ? ', ' + a.failed + ' Fehler: ' + (a.failedNames || []).join(', ') : ''))); });
    }
  }
  // Verlauf der letzten Vorgaenge (Reiter Vorgang); Bericht ueber eine Einmal-Adresse vom PC
  function renderHist(h) {
    h = Array.isArray(h) ? h : [];
    var key = JSON.stringify(h);
    if (key === S.histKey) { return; }
    S.histKey = key;
    var box = $('jHist'); clear(box);
    show('jHistBox', h.length > 0);
    h.forEach(function (x) {
      var dur = x.sec >= 60 ? Math.floor(x.sec / 60) + ' min ' + (x.sec % 60) + ' s' : (x.sec | 0) + ' s';
      var d = item(x.level, String(x.title || '') + ' - ' + String(x.result || ''), [String(x.time || ''), dur, x.bytes > 0 ? fmtSize(x.bytes) : ''].filter(Boolean).join(' · '));
      if (x.report) {
        var b = el('button', 'btn mini', 'Bericht');
        b.addEventListener('click', function () { openReport(x.id, b); });
        var a = el('div', 'act'); a.appendChild(b); d.lastChild.appendChild(a);
      }
      box.appendChild(d);
    });
  }
  // Zeitplaene vom Handy starten (nur wenn am PC freigeschaltet): Kennung -> Einmal-Bestaetigung -> Start am PC
  function schedNote(ok, t) { var p = $('jSchedMsg'); p.textContent = t || ''; p.className = 'small ' + (ok ? 'ok' : 'bad'); show('jSchedMsg', !!t); }
  function renderSched(list, msg) {
    list = Array.isArray(list) ? list : [];
    if (msg && typeof msg.t === 'number' && msg.t !== S.schedT) {
      if (S.schedT !== undefined && typeof msg.text === 'string') { schedNote(!!msg.ok, msg.text); }
      S.schedT = msg.t;
    }
    var key = JSON.stringify(list);
    if (key === S.schedKey) { return; }
    S.schedKey = key;
    var box = $('jSched'); clear(box);
    show('jSchedBox', list.length > 0);
    list.forEach(function (x) {
      var sub = [String(x.kind || ''), String(x.sub || ''), String(x.note || '')].filter(Boolean).join(' · ');
      var d = item(x.running ? 'Info' : (x.ok ? 'OK' : 'Grey'), String(x.title || ''), sub);
      if (x.ok && typeof x.id === 'string' && /^[0-9a-f]{16}$/.test(x.id)) {
        var b = el('button', 'btn mini', 'Starten');
        b.addEventListener('click', function () { startSched(x.id, b); });
        var a = el('div', 'act'); a.appendChild(b); d.lastChild.appendChild(a);
      }
      box.appendChild(d);
    });
  }
  function startSched(id, b) {
    b.disabled = true;
    api('POST', '/api/schedule/prepare', { id: id }).then(function (j) {
      if (j.__status === 401) { b.disabled = false; needPair('Nicht mehr gekoppelt.'); return; }
      if (!j.ok || typeof j.nonce !== 'string') { b.disabled = false; schedNote(false, j.error || 'Start nicht moeglich'); return; }
      var txt = String(j.text || j.title || '');
      ask('Zeitplan starten?', txt, 'Ja, starten', 'primary').then(function (ok) {
        if (!ok) { b.disabled = false; return; }
        var fail = function () { b.disabled = false; schedNote(false, 'HUMig nicht erreichbar'); };
        var done = function (r) {
          b.disabled = false;
          if (!r.ok) { schedNote(false, r.error || 'Start nicht moeglich'); return; }
          schedNote(true, 'Angefordert - HUMig prueft die Aufgabe und startet sie ...');
          schedule(500);
        };
        api('POST', '/api/schedule/run', { id: id, nonce: j.nonce }).then(function (r) {
          // Bestaetigung abgelaufen (Dialog laenger als 30 s offen): einmal neu holen - nur fuer denselben Eintrag
          if (r.__status !== 403) { done(r); return; }
          api('POST', '/api/schedule/prepare', { id: id }).then(function (j2) {
            if (!j2.ok || typeof j2.nonce !== 'string' || String(j2.text || j2.title || '') !== txt) { done(r); return; }
            api('POST', '/api/schedule/run', { id: id, nonce: j2.nonce }).then(done).catch(fail);
          }).catch(fail);
        }).catch(fail);
      });
    }).catch(function () { b.disabled = false; schedNote(false, 'HUMig nicht erreichbar'); });
  }
  function openReport(id, b) {
    b.disabled = true;
    // iPhone-App (Home-Bildschirm): kein Vorab-Fenster - nach der Adresse ein echter Link zum Antippen (60 s gueltig)
    var ios = (window.navigator.standalone === true);
    // sonst Fenster sofort im Tippen oeffnen (Popup-Sperre), Adresse danach setzen
    var w = null;
    if (!ios) { try { w = window.open('', '_blank'); if (w) { w.opener = null; } } catch (e) { w = null; } }
    function fail(msg) { b.disabled = false; if (w) { try { w.close(); } catch (e) { } } banner(msg); }
    api('POST', '/api/report', { id: String(id) }).then(function (j) {
      if (j.ok && typeof j.url === 'string' && /^\/report\/[A-Za-z0-9_-]{43}$/.test(j.url)) {
        b.disabled = false;
        if (w) { try { w.location.href = j.url; return; } catch (e) { try { w.close(); } catch (e2) { } } }
        // Link statt Knopf (eigene Geste oeffnet das Fenster); nach 60 s wieder der Knopf
        var a = el('a', 'btn mini', 'Bericht oeffnen');
        a.setAttribute('href', j.url); a.setAttribute('target', '_blank'); a.setAttribute('rel', 'noopener noreferrer');
        var p = b.parentNode;
        if (!p) { location.href = j.url; return; }
        p.replaceChild(a, b);
        var back = function () { if (a.parentNode) { a.parentNode.replaceChild(b, a); } };
        a.addEventListener('click', function () { setTimeout(back, 500); });
        setTimeout(back, 55000);
      }
      else { fail(j.error || 'Bericht nicht verfuegbar'); }
    }).catch(function () { fail('HUMig nicht erreichbar'); });
  }
  function renderJob(job) {
    S.running = !!job.running;
    show('tJob', S.running);
    var ring = document.querySelector('.ring');
    ring.classList.toggle('run', S.running);
    var p = S.running ? Math.max(0, Math.min(100, job.progress | 0)) : 0;
    $('jBar').style.strokeDashoffset = String(326.7 * (1 - p / 100));
    $('jPct').textContent = S.running ? p + '%' : '-';
    if (S.running) {
      $('jTitle').textContent = job.title || 'Vorgang laeuft';
      $('jTarget').textContent = job.target || '';
      show('jTarget', !!job.target);
      $('jStatus').textContent = job.cancel ? 'Abbruch angefordert ...' : (job.status || '');
      $('jTime').textContent = 'laeuft seit ' + fmtDur(job.elapsed) + (job.eta > 0 ? ' · noch ' + fmtEta(job.eta) : '');
      $('jBytes').textContent = job.bytesTotal > 0 ? fmtSize(job.bytesDone) + ' von ' + fmtSize(job.bytesTotal) : '';
    } else {
      $('jTitle').textContent = 'Kein Vorgang';
      $('jTarget').textContent = ''; show('jTarget', false);
      $('jStatus').textContent = job.lastTitle ? 'zuletzt: ' + job.lastTitle + (job.lastResult ? ' - ' + job.lastResult : '') : '';
      $('jTime').textContent = job.lastTime || '';
      $('jBytes').textContent = '';
    }
    show('jCancel', S.running && !job.cancel);
    renderMon(job.mon);
  }
  // Live-Anzeige wie am PC: Durchsatz, CPU, RAM mit Verlauf (letzte 60 s)
  function nums(a) { return Array.isArray(a) ? a.slice(-60).map(function (v) { v = Number(v); return isFinite(v) && v > 0 ? v : 0; }) : []; }
  function spark(id, a, max) {
    var n = a.length, pts = [];
    if (!(max > 0)) { max = 1; }
    for (var i = 0; i < n; i++) { pts.push((120 - (n - 1 - i) * 120 / 59).toFixed(1) + ',' + (35 - Math.min(1, a[i] / max) * 34).toFixed(1)); }
    $(id).setAttribute('points', pts.join(' '));
  }
  function renderMon(m) {
    var on = !!(m && typeof m === 'object');
    show('jMon', on);
    if (!on) { return; }
    $('mIo').textContent = m.io || '-'; $('mIoS').textContent = m.ioSub || '';
    $('mCpu').textContent = m.cpu || '-'; $('mCpuS').textContent = m.cpuSub || '';
    $('mRam').textContent = m.ram || '-'; $('mRamS').textContent = m.ramSub || '';
    var wr = nums(m.wr), rd = nums(m.rd), mx = Math.max.apply(null, [1].concat(wr, rd));
    spark('pWr', wr, mx); spark('pRd', rd, mx);
    spark('pCpu', nums(m.cpuH), 100); spark('pRam', nums(m.ramH), 100);
  }

  // --- Push-Meldungen (ohne Inhalt): Service Worker zeigt die Meldung und holt die Details selbst vom PC
  function pushOk() { return ('serviceWorker' in navigator) && ('PushManager' in window) && ('Notification' in window) && S.secure === true; }
  function kv(mode, fn) {
    return new Promise(function (res, rej) {
      if (!window.indexedDB) { rej(new Error('kein IndexedDB')); return; }
      var o = indexedDB.open('humig', 1);
      o.onupgradeneeded = function () { o.result.createObjectStore('kv'); };
      o.onerror = function () { rej(o.error); };
      o.onsuccess = function () {
        var db = o.result, tx = db.transaction('kv', mode), r = fn(tx.objectStore('kv'));
        tx.oncomplete = function () { db.close(); res(r ? r.result : undefined); };
        tx.onerror = function () { db.close(); rej(tx.error); };
      };
    });
  }
  function pushSub() {
    if (!('serviceWorker' in navigator) || !('PushManager' in window)) { return Promise.resolve(null); }
    return navigator.serviceWorker.getRegistration('/').then(function (r) { return r ? r.pushManager.getSubscription() : null; });
  }
  function b64u(s) {
    s = String(s || '').replace(/-/g, '+').replace(/_/g, '/'); while (s.length % 4) { s += '='; }
    var b = atob(s), a = new Uint8Array(b.length); for (var i = 0; i < b.length; i++) { a[i] = b.charCodeAt(i); } return a;
  }
  // Abo passt zum Schluessel dieses PCs? (neuer Schluessel am PC -> neu einschalten)
  function sameKey(s, key) {
    try {
      var k = s.options && s.options.applicationServerKey; if (!k) { return true; }
      var a = new Uint8Array(k), b = b64u(key); if (a.length !== b.length) { return false; }
      for (var i = 0; i < a.length; i++) { if (a[i] !== b[i]) { return false; } }
      return true;
    } catch (e) { return true; }
  }
  function pushUi(state, hint, btn, test) {
    $('nState').textContent = state; $('nHint').textContent = hint || '';
    show('nBtn', !!btn); if (btn) { $('nBtn').textContent = btn; $('nBtn').disabled = false; }
    show('nTest', !!test); $('nTest').disabled = !!S.testRun; if (!test && !S.testRun) { show('nRes', false); }
  }
  function pushState() {
    if (!S.token) { return; }
    if (!pushOk()) {
      var ios = /iPhone|iPad/.test(navigator.userAgent || '');
      pushUi('nicht moeglich', S.secure !== true ? 'Erst das Zertifikat installieren (App-Modus), dann geht es.' :
        (ios ? 'iPhone/iPad: HUMig ueber Teilen > "Zum Home-Bildschirm" hinzufuegen und von dort oeffnen (ab iOS 16.4).' : 'Dieser Browser kann keine Push-Meldungen.'), '');
      return;
    }
    api('GET', '/api/push').then(function (j) {
      S.pushKey = j.key || '';
      if (!j.ok || !S.pushKey) { pushUi('nicht verfuegbar', 'Am PC nicht verfuegbar.', ''); return; }
      if (Notification.permission === 'denied') { pushUi('blockiert', 'In den Website-Einstellungen des Browsers Benachrichtigungen fuer diese Adresse erlauben.', ''); return; }
      pushSub().then(function (s) {
        S.pushOn = !!(j.on && s && sameKey(s, S.pushKey));
        if (S.pushOn) { kv('readwrite', function (st) { st.put(S.token, 'tok'); st.put(S.info.pc || '', 'pc'); }).catch(function () { }); }
        // Abo dieser Seite mit dem am PC gespeicherten abgleichen (der Browser kann das Abo erneuern, dann ginge der Push ins Leere)
        if (S.pushOn) { api('POST', '/api/push', { endpoint: s.endpoint, sync: true }).catch(function () { }); }
        if (S.pushOn) { pushUi('an', 'Meldung, wenn ein laengerer Vorgang am PC endet (ab 20 Sekunden) - auch wenn die App zu ist. Inhalt kommt nur im selben Netz direkt vom PC.', 'Ausschalten', true); }
        else { pushUi('aus', 'Meldung aufs Handy, wenn ein laengerer Vorgang am PC endet. Laeuft ueber den Push-Dienst des Browsers (ohne Inhalt).', 'Einschalten'); }
      });
    }).catch(function () { pushUi('-', 'HUMig nicht erreichbar.', ''); });
  }
  function pushToggle() {
    $('nBtn').disabled = true;
    if (S.pushOn) {
      pushSub().then(function (s) { return s ? s.unsubscribe() : true; }).catch(function () { })
        .then(function () { return api('POST', '/api/push/off', {}); })
        .then(function () { return kv('readwrite', function (st) { st.clear(); }).catch(function () { }); })
        .then(pushState, pushState);
      return;
    }
    Notification.requestPermission().then(function (p) {
      if (p !== 'granted') { pushState(); return; }
      return navigator.serviceWorker.ready.then(function (reg) {
        var opt = { userVisibleOnly: true, applicationServerKey: b64u(S.pushKey) };
        return reg.pushManager.getSubscription().then(function (o) { return (o && !sameKey(o, S.pushKey)) ? o.unsubscribe() : true; })
          .then(function () { return reg.pushManager.subscribe(opt); }).catch(function () {
          // altes Abo mit anderem Schluessel (z. B. anderer PC/Konto): abmelden und neu
          return reg.pushManager.getSubscription().then(function (o) { return o ? o.unsubscribe() : true; }).then(function () { return reg.pushManager.subscribe(opt); });
        });
      }).then(function (sub) {
        return kv('readwrite', function (st) { st.put(S.token, 'tok'); st.put(S.info.pc || '', 'pc'); }).catch(function () { })
          .then(function () { return api('POST', '/api/push', { endpoint: sub.endpoint }); });
      }).then(function (j) {
        if (j && !j.ok) { banner(j.error || 'Einschalten nicht moeglich'); }
        pushState();
      });
    }).catch(function () { banner('Benachrichtigungen konnten nicht eingeschaltet werden'); pushState(); });
  }
  // Testmeldung: 1. Meldung direkt am Handy (ohne Push-Dienst), 2. PC schickt einen Push nur an dieses Handy,
  // 3. Ergebnis abwarten: Antwort des Push-Dienstes am PC und Rueckmeldung des Service Workers
  function errMsg(x) { return String((x && (x.name ? x.name + ': ' : '') + (x.message || '')) || x || 'unbekannt'); }
  function testRes(t) { $('nRes').textContent = t; show('nRes', true); }
  function testDone(t) { S.testRun = false; $('nTest').disabled = false; testRes(t); }
  function pushTest() {
    if (S.testRun) { return; }
    S.testRun = true; $('nTest').disabled = true;
    testRes('Testmeldung wird vorbereitet ...');
    var local = 'nicht geprueft';
    // Zeitgrenze 8 s: haengt der Service Worker oder die Anzeige, geht der Test trotzdem weiter
    var limit = new Promise(function (res) { setTimeout(function () { if (local === 'nicht geprueft') { local = 'keine Antwort (8 s)'; } res(); }, 8000); });
    Promise.race([limit, navigator.serviceWorker.ready.then(function (reg) {
      return reg.showNotification('HUMig Test (direkt am Handy)', { body: 'Diese Meldung kommt ohne Push-Dienst. Gleich folgt die Testmeldung vom PC.', icon: '/icon-192.png', tag: 'humig-test-direkt' })
        .then(function () { local = 'ausgeloest'; }, function (x) { local = 'Fehler ' + errMsg(x); });
    }).catch(function (x) { local = 'Fehler ' + errMsg(x); })])
      .then(function () { return pushSub().catch(function () { return null; }); })
      .then(function (s) { return api('POST', '/api/push/test', { endpoint: s ? s.endpoint : '', local: local, perm: (window.Notification && Notification.permission) || '' }); })
      .then(function (j) {
        if (j.__status === 401) { S.testRun = false; $('nTest').disabled = false; needPair('Nicht mehr gekoppelt.'); return; }
        if (!j.ok) { testDone('Direkte Meldung: ' + local + '. Testmeldung vom PC nicht moeglich: ' + (j.error || 'Fehler')); return; }
        testRes('Direkte Meldung: ' + local + '. Testmeldung vom PC angefordert - Ergebnis kommt in bis zu 30 Sekunden ...');
        testWait(local, 0);
      }).catch(function () { testDone('Direkte Meldung: ' + local + '. HUMig nicht erreichbar.'); });
  }
  function testWait(local, n) {
    setTimeout(function () {
      api('GET', '/api/push').then(function (j) {
        if (j.__status === 401) { S.testRun = false; $('nTest').disabled = false; needPair('Nicht mehr gekoppelt.'); return; }
        var t = j.test || {}, a = t.ack, s = t.sent;
        var sent = s ? (s.code ? 'Push-Dienst hat angenommen (HTTP ' + s.code + ')' : 'Push-Dienst nicht erreicht (' + (s.err || 'Fehler') + ')') : 'noch keine Antwort vom Push-Dienst';
        if (s && s.code && (s.code < 200 || s.code >= 300)) { sent = 'Push-Dienst hat abgelehnt (HTTP ' + s.code + ')'; }
        if (a) {
          testDone('Direkte Meldung: ' + local + '. ' + sent + '. Push ist am Handy angekommen, ' + (a.shown ? 'Meldung angezeigt' : 'Anzeige gescheitert: ' + a.err) + '.');
          return;
        }
        if (n >= 9 || (s && !(s.code >= 200 && s.code < 300))) {
          testDone('Direkte Meldung: ' + local + '. ' + sent + '. Am Handy ist KEIN Push angekommen (der Service Worker hat sich nicht gemeldet).');
          return;
        }
        testWait(local, n + 1);
      }).catch(function () { if (n >= 9) { testDone('HUMig nicht erreichbar.'); } else { testWait(local, n + 1); } });
    }, 3000);
  }

  // --- Aktionen
  function ask(title, text, yes, cls) {
    return new Promise(function (res) {
      $('mTitle').textContent = title; $('mText').textContent = text; show('modal', true);
      $('mYes').textContent = yes || 'Ja, abbrechen'; $('mYes').className = 'btn ' + (cls || 'danger');
      var done = function (v) { show('modal', false); $('mYes').onclick = null; $('mNo').onclick = null; res(v); };
      $('mYes').onclick = function () { done(true); }; $('mNo').onclick = function () { done(false); };
    });
  }
  function cancelJob() {
    var t = (S.info.job && S.info.job.title) || 'den laufenden Vorgang';
    ask('Abbrechen?', '"' + t + '" am PC ' + (S.info.pc || '') + ' abbrechen? Bereits kopierte Daten bleiben erhalten.').then(function (ok) {
      if (!ok) { return; }
      $('jCancel').disabled = true;
      api('POST', '/api/cancel', { confirm: true }).then(function (j) {
        $('jCancel').disabled = false;
        if (j.__status === 401) { needPair('Nicht mehr gekoppelt.'); return; }
        if (!j.ok) { banner(j.error || 'Abbrechen nicht moeglich'); }
        schedule(300);
      }).catch(function () { $('jCancel').disabled = false; banner('HUMig nicht erreichbar'); });
    });
  }
  function refresh() {
    $('sRefresh').disabled = true;
    api('POST', '/api/refresh', {}).then(function () { setTimeout(function () { $('sRefresh').disabled = false; poll(); }, 2500); })
      .catch(function () { $('sRefresh').disabled = false; });
  }
  function unpair() {
    ask('Entkoppeln?', 'Dieses Handy von HUMig entkoppeln? Danach ist wieder ein Code aus HUMig noetig.').then(function (ok) {
      if (!ok) { return; }
      api('POST', '/api/unpair', {}).then(function () { needPair(''); }).catch(function () { needPair(''); });
    });
  }

  // --- Zertifikat / App: Service Worker nur mit vertrauenswuerdigem Zertifikat
  function certState(ok) {
    S.secure = ok;
    var p = $('certState');
    p.textContent = ok ? 'vertrauenswuerdig' : 'noch nicht installiert';
    p.className = 'pill ' + (ok ? 'ok' : 'warn');
    $('mCert').textContent = ok ? 'verschluesselt, Zertifikat vertraut' : 'verschluesselt, Zertifikat nicht installiert';
  }
  function initSw() {
    if (!('serviceWorker' in navigator) || !window.isSecureContext) { certState(false); return; }
    navigator.serviceWorker.register('/sw.js', { scope: '/' }).then(function () { certState(true); }).catch(function () { certState(false); });
  }

  // --- Start
  document.addEventListener('DOMContentLoaded', function () {
    $('pName').value = guessName();
    var m = /[#&]c=(\d{6})/.exec(location.hash || '');
    if (m) { $('pCode').value = m[1]; try { history.replaceState(null, '', location.pathname); } catch (e) { } }
    $('pBtn').addEventListener('click', pair);
    $('pCode').addEventListener('keydown', function (e) { if (e.key === 'Enter') { pair(); } });
    $('sRefresh').addEventListener('click', refresh);
    $('jCancel').addEventListener('click', cancelJob);
    $('mUnpair').addEventListener('click', unpair);
    $('nBtn').addEventListener('click', pushToggle);
    $('nTest').addEventListener('click', pushTest);
    $('jFollow').addEventListener('change', function () { S.follow = $('jFollow').checked; });
    Array.prototype.forEach.call(document.querySelectorAll('.tabs button'), function (b) { b.addEventListener('click', function () { setView(b.getAttribute('data-tab')); }); });
    document.addEventListener('visibilitychange', function () { if (!document.hidden) { schedule(50); } else { clearTimeout(S.timer); } });
    initSw();
    if (S.token) { setView('vStatus'); poll(); } else { setView('vPair'); }
  });
})();
'@

$script:HMRemoteSw = @'
'use strict';
var CACHE = 'humig-{{VERSION}}';
var SHELL = ['/', '/app.js', '/app.css', '/manifest.webmanifest', '/icon-192.png', '/icon-512.png'];
self.addEventListener('install', function (e) {
  e.waitUntil(caches.open(CACHE).then(function (c) { return c.addAll(SHELL); }).then(function () { return self.skipWaiting(); }));
});
self.addEventListener('activate', function (e) {
  e.waitUntil(caches.keys().then(function (ks) {
    return Promise.all(ks.filter(function (k) { return k !== CACHE; }).map(function (k) { return caches.delete(k); }));
  }).then(function () { return self.clients.claim(); }));
});
// Push ohne Inhalt: Stand beim PC nachfragen (nur im selben Netz erreichbar), sonst allgemeine Meldung
function kvGet(k) {
  return new Promise(function (res) {
    try {
      var o = indexedDB.open('humig', 1);
      o.onupgradeneeded = function () { o.result.createObjectStore('kv'); };
      o.onerror = function () { res(''); };
      o.onsuccess = function () {
        var db = o.result, r;
        try { r = db.transaction('kv', 'readonly').objectStore('kv').get(k); } catch (x) { db.close(); res(''); return; }
        r.onsuccess = function () { db.close(); res(r.result || ''); };
        r.onerror = function () { db.close(); res(''); };
      };
    } catch (x) { res(''); }
  });
}
// Rueckmeldung an den PC nach einem Push (angekommen, angezeigt oder Fehler) - nur im selben Netz, Fehler hier bleiben still
function ack(tok, shown, err, pcOk) {
  if (!tok) { return Promise.resolve(); }
  var ctl = ('AbortController' in self) ? new AbortController() : null;
  var t = setTimeout(function () { if (ctl) { ctl.abort(); } }, 6000);
  var perm = ''; try { perm = (self.Notification && self.Notification.permission) || ''; } catch (x) { perm = ''; }
  return fetch('/api/push/ack', { method: 'POST', headers: { Authorization: 'Bearer ' + tok, 'Content-Type': 'application/json' }, cache: 'no-store', credentials: 'omit', signal: ctl ? ctl.signal : undefined,
    body: JSON.stringify({ shown: !!shown, err: String(err || '').slice(0, 200), pc: !!pcOk, perm: perm, v: '{{VERSION}}' }) })
    .then(function () { clearTimeout(t); }, function () { clearTimeout(t); });
}
function errText(x) { return String((x && (x.name ? x.name + ': ' : '') + (x.message || '')) || x || 'unbekannt'); }
self.addEventListener('push', function (e) {
  var pc = '', tok = '', pcOk = false;
  var shown = Promise.all([kvGet('tok'), kvGet('pc')]).then(function (v) {
    pc = v[1] || ''; tok = v[0] || '';
    if (!v[0]) { throw new Error('kein Token'); }
    var ctl = ('AbortController' in self) ? new AbortController() : null;
    var t = setTimeout(function () { if (ctl) { ctl.abort(); } }, 6000);
    return fetch('/api/state?since=2147483647', { headers: { Authorization: 'Bearer ' + v[0] }, cache: 'no-store', credentials: 'omit', signal: ctl ? ctl.signal : undefined })
      .then(function (r) { return r.json(); }).then(function (j) { clearTimeout(t); return j; }, function (x) { clearTimeout(t); throw x; });
  }).then(function (j) {
    pcOk = true;
    var job = (j && j.job) || {}, nt = j && j.notice;
    // Text vom PC (z. B. Fehler im App-Updates-Zeitplan), wenn er frisch ist - sonst Stand des Vorgangs
    var fresh = nt && (typeof nt.age === 'number' ? (nt.age >= 0 && nt.age < 900) : Math.abs(Date.now() - Number(nt.t)) < 15 * 60000);
    if (fresh && typeof nt.text === 'string' && nt.text) {
      return self.registration.showNotification('HUMig ' + String((j && j.pc) || pc), { body: nt.text, icon: '/icon-192.png', tag: 'humig-job', renotify: true });
    }
    var body = job.running ? (String(job.title || 'Vorgang') + ' laeuft') : (job.lastTitle ? String(job.lastTitle) + ' - ' + String(job.lastResult || 'fertig') : 'Vorgang beendet');
    return self.registration.showNotification('HUMig ' + String((j && j.pc) || pc), { body: body, icon: '/icon-192.png', tag: 'humig-job', renotify: true });
  }).catch(function () {
    return self.registration.showNotification('HUMig ' + pc, { body: 'Vorgang am PC beendet - Details in der App (im selben Netz wie der PC)', icon: '/icon-192.png', tag: 'humig-job', renotify: true });
  });
  // Ergebnis der Anzeige an den PC melden (Push-Meldung kommt nicht an: so laesst sich eingrenzen, ob der Push das Handy erreicht)
  e.waitUntil(shown.then(function () { return ack(tok, true, '', pcOk); }, function (x) { return ack(tok, false, errText(x), pcOk); }));
});
self.addEventListener('notificationclick', function (e) {
  e.notification.close();
  e.waitUntil(self.clients.matchAll({ type: 'window', includeUncontrolled: true }).then(function (cs) {
    for (var i = 0; i < cs.length; i++) { if ('focus' in cs[i]) { return cs[i].focus(); } }
    return self.clients.openWindow('/');
  }));
});
self.addEventListener('fetch', function (e) {
  var u = new URL(e.request.url);
  // Daten nie zwischenspeichern; nur die Seitenhuelle (zuerst Netz, offline aus dem Speicher)
  if (u.origin !== location.origin || u.pathname.indexOf('/api/') === 0 || u.pathname.indexOf('/report/') === 0 || u.pathname === '/ca.cer' || e.request.method !== 'GET') { return; }
  e.respondWith(fetch(e.request).then(function (r) {
    if (r && r.ok && SHELL.indexOf(u.pathname) >= 0) { var cp = r.clone(); caches.open(CACHE).then(function (c) { c.put(e.request, cp); }); }
    return r;
  }).catch(function () { return caches.match(e.request).then(function (m) { return m || caches.match('/'); }); }));
});
'@

# Alle Dateien der Webseite. Icons: PNG-Bytes (192/512), Ca: CA-Zertifikat (DER) oder leer
function Get-HMRemoteWebFiles {
    param([string]$Version = '', [string]$Pc = '', [byte[]]$Icon192 = $null, [byte[]]$Icon512 = $null, [byte[]]$Ca = $null)
    $u8 = New-Object System.Text.UTF8Encoding $false
    $man = [ordered]@{
        name = "HUMig $Pc".Trim(); short_name = 'HUMig'; description = 'HUMig Fernbedienung'; id = '/'; start_url = '/'; scope = '/'
        display = 'standalone'; orientation = 'portrait'; background_color = '#1e1e2e'; theme_color = '#1e1e2e'; lang = 'de'
        icons = @(
            [ordered]@{ src = '/icon-192.png'; sizes = '192x192'; type = 'image/png'; purpose = 'any' }
            [ordered]@{ src = '/icon-512.png'; sizes = '512x512'; type = 'image/png'; purpose = 'any' }
            [ordered]@{ src = '/icon-512.png'; sizes = '512x512'; type = 'image/png'; purpose = 'maskable' }
        )
    }
    $f = @{
        '/index.html'           = @{ Type = 'text/html; charset=utf-8'; Bytes = $u8.GetBytes($script:HMRemoteHtml) }
        '/app.css'              = @{ Type = 'text/css; charset=utf-8'; Bytes = $u8.GetBytes($script:HMRemoteCss) }
        '/app.js'               = @{ Type = 'application/javascript; charset=utf-8'; Bytes = $u8.GetBytes($script:HMRemoteJs) }
        '/sw.js'                = @{ Type = 'application/javascript; charset=utf-8'; Bytes = $u8.GetBytes(($script:HMRemoteSw -replace '\{\{VERSION\}\}', ($Version -replace '[^0-9A-Za-z.\-]', ''))); NoStore = $true }
        '/manifest.webmanifest' = @{ Type = 'application/manifest+json; charset=utf-8'; Bytes = $u8.GetBytes((ConvertTo-Json -InputObject $man -Depth 4)) }
    }
    if ($Icon192) { $f['/icon-192.png'] = @{ Type = 'image/png'; Bytes = $Icon192 } }
    if ($Icon512) { $f['/icon-512.png'] = @{ Type = 'image/png'; Bytes = $Icon512 } }
    if ($Ca) { $f['/ca.cer'] = @{ Type = 'application/x-x509-ca-cert'; Bytes = $Ca; NoStore = $true; Disposition = 'attachment; filename="HUMig-CA.cer"' } }
    return $f
}
