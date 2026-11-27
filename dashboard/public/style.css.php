:root{
  --bg:#f5f6f8;--card:#fff;--line:#e5e7eb;--line2:#eef0f3;--text:#111827;--muted:#6b7280;--soft:#f3f4f6;
  --accent:#4f46e5;--accent-soft:#eef2ff;--green:#16a34a;--green-soft:#dcfce7;--amber:#b45309;--amber-soft:#fef3c7;
  --red:#dc2626;--red-soft:#fee2e2;--radius:12px;
}
*{box-sizing:border-box}
html,body{margin:0;background:var(--bg);color:var(--text)}
body{font:14px/1.5 -apple-system,BlinkMacSystemFont,"Segoe UI",Inter,Roboto,"Helvetica Neue",Arial,sans-serif;-webkit-font-smoothing:antialiased}
a{color:var(--accent);text-decoration:none}a:hover{text-decoration:underline}
h1,h2,h3{margin:0;font-weight:600;letter-spacing:-.01em}
.i{width:18px;height:18px;flex:none}
.muted{color:var(--muted)}.small{font-size:12.5px}.nowrap{white-space:nowrap}.right{text-align:right}

/* Layout */
.app{display:flex;min-height:100vh}
.side{width:236px;flex:none;background:var(--card);border-right:1px solid var(--line);display:flex;flex-direction:column;padding:18px 12px;position:sticky;top:0;height:100vh}
.brand{display:flex;align-items:center;gap:10px;padding:2px 8px 18px}
.brand div b{display:block;font-size:15px}.brand div span{display:block;font-size:12px;color:var(--muted)}
.logo{width:34px;height:34px;border-radius:9px;background:var(--accent);color:#fff;font-weight:700;display:grid;place-items:center;font-size:16px;flex:none}
.side nav{display:flex;flex-direction:column;gap:2px}
.side nav a,.signout{display:flex;align-items:center;gap:10px;padding:9px 10px;border-radius:8px;color:#374151;font-weight:500}
.side nav a:hover,.signout:hover{background:var(--soft);text-decoration:none}
.side nav a.on{background:var(--accent-soft);color:var(--accent)}
.side .grow{flex:1}
.signout{color:var(--muted)}
.main{flex:1;min-width:0;padding:28px 32px 40px;display:flex;flex-direction:column;gap:20px;max-width:1280px}
.pagehead{display:flex;align-items:flex-end;justify-content:space-between;gap:16px;flex-wrap:wrap}
.pagehead h1{font-size:24px}.pagehead p{margin:4px 0 0;color:var(--muted)}
.actions{display:flex;gap:8px;align-items:center;flex-wrap:wrap}

/* Cards */
.card{background:var(--card);border:1px solid var(--line);border-radius:var(--radius);padding:20px;min-width:0;max-width:100%}
.main>*{min-width:0}
.card.flush{padding:0;overflow:hidden}
.cardhead{display:flex;align-items:center;gap:10px;margin-bottom:14px;flex-wrap:wrap}
.cardhead h2{font-size:16px;display:flex;align-items:center;gap:8px}
.cardhead .muted{font-size:13px}.cardhead .badge{margin-left:auto}
.lead{margin:-4px 0 14px;color:var(--muted);max-width:760px}
.two{display:grid;grid-template-columns:1fr 1fr;gap:20px}
.empty{padding:28px 20px;text-align:center;color:var(--muted);margin:0}
.foot{font-size:12.5px;color:var(--muted);margin:0}

/* Buttons */
.btn{display:inline-flex;align-items:center;gap:6px;height:36px;padding:0 14px;border-radius:8px;border:1px solid var(--line);background:var(--card);color:var(--text);font:inherit;font-weight:500;cursor:pointer;white-space:nowrap;text-decoration:none}
.btn:hover{background:var(--soft);text-decoration:none}
.btn.primary{background:var(--accent);border-color:var(--accent);color:#fff}.btn.primary:hover{background:#4338ca}
.btn.danger{color:var(--red);border-color:#fecaca}.btn.danger:hover{background:var(--red-soft)}
.btn.small{height:30px;padding:0 10px;font-size:13px}
.btn.icon{width:36px;padding:0;justify-content:center}
.btn .i{width:16px;height:16px}

/* Badges, alerts */
.badge{display:inline-flex;align-items:center;gap:5px;padding:2px 9px;border-radius:999px;font-size:12px;font-weight:500;background:var(--soft);color:var(--muted);white-space:nowrap}
.badge.green{background:var(--green-soft);color:var(--green)}
.badge.amber{background:var(--amber-soft);color:var(--amber)}
.badge.red{background:var(--red-soft);color:var(--red)}
.flash{display:flex;align-items:center;gap:8px;padding:10px 14px;border-radius:10px;background:var(--green-soft);color:#14532d;font-weight:500}
.alert{display:flex;gap:10px;align-items:flex-start;padding:12px 14px;border-radius:10px;background:var(--amber-soft);color:#78350f}
.alert b{display:block}.alert .i{margin-top:2px}
.status-line{margin:0 0 14px;padding:8px 12px;border-radius:8px;font-size:13px}
.status-line.ok{background:var(--green-soft);color:#14532d}.status-line.bad{background:var(--red-soft);color:#7f1d1d}

/* KPIs */
.kpis{display:grid;grid-template-columns:repeat(4,1fr);gap:16px}
.kpi{background:var(--card);border:1px solid var(--line);border-radius:var(--radius);padding:16px 18px;display:flex;flex-direction:column;gap:2px}
.kpi span{color:var(--muted);font-size:13px}.kpi b{font-size:26px;font-weight:600;letter-spacing:-.02em}.kpi small{color:var(--muted);font-size:12.5px}
.kpi.warn{border-color:#fcd34d}

/* Setup checklist */
.setup .progress{height:6px;border-radius:999px;background:var(--soft);overflow:hidden;margin:-4px 0 12px}
.setup .progress i{display:block;height:100%;background:var(--accent)}
.steps{list-style:none;margin:0;padding:0;display:flex;flex-direction:column}
.steps li{display:flex;align-items:center;gap:12px;padding:10px 0;border-top:1px solid var(--line2)}
.steps li div{flex:1;min-width:0}.steps li b{display:block;font-weight:500}.steps li span{font-size:13px}
.steps li.done b{color:var(--muted);text-decoration:line-through}
.tick{width:22px;height:22px;border-radius:50%;border:1.5px solid #d1d5db;display:grid;place-items:center;flex:none}
.done .tick{background:var(--green);border-color:var(--green);color:#fff}.tick .i{width:14px;height:14px}

/* Tables */
.tablewrap{overflow-x:auto}
.table{width:100%;border-collapse:collapse}
.table th{text-align:left;font-size:12px;font-weight:500;color:var(--muted);text-transform:uppercase;letter-spacing:.03em;padding:10px 14px;background:#fafafb;border-bottom:1px solid var(--line);white-space:nowrap}
.table td{padding:10px 14px;border-bottom:1px solid var(--line2);vertical-align:middle}
.table tbody tr:last-child td{border-bottom:0}
.table tbody tr:hover td{background:#fafbfc}
.table tr.gone td{opacity:.55}
.table code{font:12.5px ui-monospace,SFMono-Regular,Menlo,monospace;background:var(--soft);padding:2px 6px;border-radius:5px}
.card:not(.flush) .table th:first-child,.card:not(.flush) .table td:first-child{padding-left:0}
.who{display:flex;align-items:center;gap:10px;min-width:170px}
.who div b{display:block;font-weight:500}.who div span{display:block;font-size:12.5px;color:var(--muted)}
.av{width:32px;height:32px;border-radius:50%;display:grid;place-items:center;color:#fff;font-weight:600;font-size:12px;flex:none}

/* Week */
.week th.today,.week td.today{background:var(--accent-soft)}
.week th.weekend,.week td.weekend{background:#fafafa}
.week th span{color:var(--text);font-weight:600}
.daycell{display:flex;flex-direction:column;gap:1px;font-size:12px;color:var(--muted);min-width:88px}
.daycell b{font-size:13.5px;color:var(--text);display:inline-flex;align-items:center;gap:6px}
b.lvl::before,i.key{content:"";display:inline-block;width:8px;height:8px;border-radius:50%;background:#f59e0b}
i.key{margin-right:6px}
b.lvl.full::before,i.key.full{background:#16a34a}b.lvl.mid::before,i.key.mid{background:#3b82f6}
.legend{display:flex;gap:16px;flex-wrap:wrap;font-size:12.5px;color:var(--muted);align-items:center}
.datepick input{height:36px;border:1px solid var(--line);border-radius:8px;padding:0 10px;font:inherit;background:var(--card);color:var(--text)}

/* Bars */
.hbar{margin:12px 0}
.hbar .t{display:flex;justify-content:space-between;gap:10px;font-size:13px;margin-bottom:5px}
.hbar .track{height:8px;border-radius:999px;background:var(--soft);overflow:hidden}
.hbar .track i{display:block;height:100%;border-radius:999px}

/* Forms */
.form{display:flex;flex-direction:column;gap:14px}
.form.row{flex-direction:row;flex-wrap:wrap;align-items:flex-end;gap:12px}
.form label{display:flex;flex-direction:column;gap:5px;font-size:13px;font-weight:500;color:#374151;flex:1;min-width:160px}
.form label.wide{flex:3;min-width:260px}
.form input:not([type=checkbox]){height:38px;padding:0 12px;border:1px solid var(--line);border-radius:8px;font:inherit;font-weight:400;color:var(--text);background:#fff}
.form input:focus{outline:none;border-color:var(--accent);box-shadow:0 0 0 3px var(--accent-soft)}
.form label.check{flex-direction:row;align-items:center;gap:8px;flex:0 0 auto;min-width:0;font-weight:400;color:var(--muted);height:38px}
fieldset{border:0;padding:0;margin:0}
legend{font-weight:600;font-size:13.5px;margin-bottom:8px}
.chips{display:flex;flex-wrap:wrap;gap:8px}
.chip{display:inline-flex !important;flex-direction:row !important;align-items:center;gap:7px !important;padding:6px 12px;border:1px solid var(--line);border-radius:999px;cursor:pointer;flex:0 0 auto !important;min-width:0 !important;font-weight:400 !important}
.chip:has(input:checked){border-color:var(--accent);background:var(--accent-soft);color:var(--accent)}
.chip input{accent-color:var(--accent);margin:0}
.toggles{display:flex;flex-direction:column;gap:4px}
.toggle{display:flex !important;flex-direction:row !important;align-items:center;gap:12px !important;padding:8px 0;cursor:pointer;font-weight:400 !important}
.toggle input{position:absolute;opacity:0;pointer-events:none}
.toggle span{width:36px;height:20px;border-radius:999px;background:#d1d5db;position:relative;flex:none;transition:background .15s}
.toggle span::after{content:"";position:absolute;top:2px;left:2px;width:16px;height:16px;border-radius:50%;background:#fff;transition:left .15s;box-shadow:0 1px 2px rgba(0,0,0,.2)}
.toggle input:checked+span{background:var(--accent)}.toggle input:checked+span::after{left:18px}
.toggle input:focus-visible+span{box-shadow:0 0 0 3px var(--accent-soft)}
.toggle b{display:block;font-weight:500;color:var(--text)}.toggle small{color:var(--muted);font-size:12.5px}
.hints{margin:14px 0 0;padding-left:18px;color:var(--muted);font-size:13px;display:flex;flex-direction:column;gap:4px}

/* Manage menu */
details.menu{position:relative;display:inline-block}
details.menu summary{list-style:none}details.menu summary::-webkit-details-marker{display:none}
details.menu .pop{position:absolute;right:0;top:36px;z-index:10;width:320px;background:#fff;border:1px solid var(--line);border-radius:12px;box-shadow:0 12px 32px rgba(17,24,39,.14);padding:16px;text-align:left;display:flex;flex-direction:column;gap:12px}
details.menu .pop label{min-width:0}
.poprow{display:flex;gap:8px;flex-wrap:wrap;padding-top:12px;border-top:1px solid var(--line2)}
.poprow form{margin:0}

/* New setup code */
.newcode{border-color:#a7f3d0;background:linear-gradient(#fff,#f0fdf4)}
.newcode h2 .i{color:var(--green)}
.newcode p{margin:0 0 12px}
.newcode h3{font-size:14px;margin:6px 0 4px}.newcode ol{margin:0;padding-left:18px;line-height:1.7}
.code{display:flex;align-items:center;gap:10px;background:#fff;border:1px solid var(--line);border-radius:10px;padding:10px 12px;margin-bottom:16px}
.code code{font:600 14px ui-monospace,SFMono-Regular,Menlo,monospace;word-break:break-all;flex:1}
pre{background:#111827;color:#e5e7eb;border-radius:8px;padding:10px 12px;overflow-x:auto;font-size:12px;line-height:1.6;margin:6px 0}

/* Sign in */
.login{max-width:380px;margin:14vh auto 0;background:var(--card);border:1px solid var(--line);border-radius:16px;padding:28px;display:flex;flex-direction:column;gap:14px}
.login .brand{padding:0 0 6px}.login h1{font-size:20px}
.login label{display:flex;flex-direction:column;gap:5px;font-size:13px;font-weight:500;color:#374151}
.login input{height:40px;padding:0 12px;border:1px solid var(--line);border-radius:8px;font:inherit}
.login input:focus{outline:none;border-color:var(--accent);box-shadow:0 0 0 3px var(--accent-soft)}
.login .btn{height:40px;justify-content:center}
.err{margin:0;padding:8px 12px;border-radius:8px;background:var(--red-soft);color:var(--red);font-size:13px}

/* Small screens: the sidebar becomes a top bar */
@media (max-width:1100px){.kpis{grid-template-columns:repeat(2,1fr)}}
@media (max-width:860px){
  .app{flex-direction:column}
  .side{width:auto;height:auto;position:static;flex-direction:row;align-items:center;padding:10px 12px;border-right:0;border-bottom:1px solid var(--line);overflow-x:auto;gap:6px}
  .brand{padding:0 8px 0 0}.brand div{display:none}
  .side nav{flex-direction:row}.side nav a span,.signout span{display:none}.side .grow{flex:1}
  .main{padding:18px 16px 32px}
  .two{grid-template-columns:1fr}
}
@media (max-width:520px){.kpis{grid-template-columns:1fr}}
