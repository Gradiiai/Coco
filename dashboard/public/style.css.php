:root{
  --page:#e9ebef;--shell:#f6f7f9;--card:#ffffff;--line:#e6e8ec;--text:#16181d;--muted:#7a808a;--soft:#f1f3f6;
  --blue:#3b82f6;--blue-soft:#dbe8ff;--green:#22c55e;--green2:#16a34a;--violet:#8b5cf6;--violet2:#7c3aed;--amber:#f59e0b;
  --shadow:0 1px 2px rgba(16,24,40,.04),0 6px 18px rgba(16,24,40,.06);
}
*{box-sizing:border-box}
html{background:var(--page)}
body{margin:0;color:var(--text);font:14px/1.45 -apple-system,BlinkMacSystemFont,"Segoe UI",Inter,Roboto,sans-serif;padding:20px 16px}
a{color:inherit;text-decoration:none}
.shell{max-width:1320px;margin:0 auto;background:var(--shell);border-radius:32px;padding:16px;display:flex;gap:16px;box-shadow:var(--shadow)}
.side{width:64px;flex:none;background:var(--card);border-radius:24px;display:flex;flex-direction:column;align-items:center;gap:14px;padding:16px 0;box-shadow:var(--shadow)}
.logo{width:40px;height:40px;border-radius:14px;background:linear-gradient(135deg,#60a5fa,#2563eb);color:#fff;font-weight:800;display:grid;place-items:center;font-size:18px}
.side .ico{width:40px;height:40px;border-radius:50%;display:grid;place-items:center;color:var(--muted);border:1px solid var(--line);background:var(--card)}
.side .ico.on{background:var(--blue-soft);color:var(--blue);border-color:transparent}
.side .grow{flex:1}
.main{flex:1;min-width:0;display:flex;flex-direction:column;gap:16px}
.top{background:var(--card);border-radius:24px;padding:12px;display:flex;align-items:center;gap:10px;flex-wrap:wrap;box-shadow:var(--shadow)}
.pill{display:inline-flex;align-items:center;gap:8px;height:40px;padding:0 16px;border-radius:999px;background:var(--card);border:1px solid var(--line);color:var(--text);font-weight:500;white-space:nowrap}
.pill.on{background:linear-gradient(#fff,#eef3ff);border-color:#cfdcf5;box-shadow:inset 0 0 0 1px #fff,0 2px 6px rgba(59,130,246,.15)}
.pill svg{width:16px;height:16px}
.spacer{flex:1}
.faces{display:flex;align-items:center}
.av{width:36px;height:36px;border-radius:50%;display:grid;place-items:center;color:#fff;font-weight:700;font-size:13px;border:2px solid #fff;flex:none}
.faces .av{margin-left:-10px}.faces .av:first-child{margin-left:0}
.av.more{background:#fff;color:var(--muted);border:1px solid var(--line)}
.card{background:var(--card);border-radius:24px;padding:20px;box-shadow:var(--shadow);min-width:0}
.card h2{font-size:26px;font-weight:600;margin:0;letter-spacing:-.01em}
.card h3{font-size:20px;font-weight:600;margin:0}
.head{display:flex;align-items:center;gap:10px;flex-wrap:wrap;margin-bottom:16px}
.muted{color:var(--muted)}.small{font-size:12px}
input[type=date]{font:inherit;border:0;background:transparent;color:var(--text)}
/* week grid */
.grid{overflow-x:auto}
.grid table{border-collapse:separate;border-spacing:8px;min-width:900px;width:100%}
.grid th{font-weight:500;color:var(--muted);font-size:12px}
.grid th.day{background:var(--card);border:1px solid var(--line);border-radius:14px;padding:6px 0;line-height:1.3;min-width:96px}
.grid th.day b{display:block;color:var(--text);font-size:14px;font-weight:600}
.grid th.day.today{background:var(--blue);border-color:var(--blue);color:#dbeafe}.grid th.day.today b{color:#fff}
.grid th.day.weekend{background:#eef0f3}
.who{display:flex;align-items:center;gap:12px;background:var(--card);border:1px solid var(--line);border-radius:18px;padding:10px 14px;min-width:220px}
.who b{display:block;font-size:15px;font-weight:600}
.cell{height:60px;border-radius:16px;background:var(--soft);position:relative}
.cell.weekend{background:repeating-linear-gradient(135deg,#e7e9ee 0 6px,#f3f4f7 6px 12px)}
.cell.today{box-shadow:inset 0 0 0 2px var(--blue)}
.bar{position:absolute;inset:0;border-radius:16px;color:#fff;padding:8px 10px;display:flex;flex-direction:column;justify-content:center;font-size:12px;line-height:1.25}
.bar b{font-size:14px}
.bar.full{background:linear-gradient(135deg,#34d399,#16a34a)}
.bar.mid{background:linear-gradient(135deg,#60a5fa,#2563eb)}
.bar.low{background:linear-gradient(135deg,#fbbf24,#f59e0b)}
.bar .m{opacity:.9}
.legend{display:flex;gap:14px;flex-wrap:wrap;font-size:12px;color:var(--muted)}
.dot{display:inline-block;width:10px;height:10px;border-radius:50%;margin-right:6px;vertical-align:-1px}
/* lower row */
.row3{display:grid;grid-template-columns:1.2fr 1fr 1fr;gap:16px}
@media (max-width:1000px){.row3{grid-template-columns:1fr}.side{display:none}}
.today-list{display:grid;grid-template-columns:repeat(auto-fill,minmax(220px,1fr));gap:12px}
.person{border:1px solid var(--line);border-radius:18px;padding:14px;text-align:center;background:linear-gradient(#fff,#fafbfc)}
.person .av{margin:0 auto 8px;width:48px;height:48px;font-size:16px}
.person b{display:block;font-size:15px}
.tag{display:inline-flex;align-items:center;gap:6px;margin-top:10px;padding:6px 12px;border-radius:12px;background:var(--soft);font-size:12px;font-weight:500}
.hbar{margin:10px 0}
.hbar .t{display:flex;justify-content:space-between;font-size:13px;margin-bottom:5px}
.hbar .track{height:10px;border-radius:999px;background:var(--soft);overflow:hidden}
.hbar .fill{height:100%;border-radius:999px}
.empty{padding:28px;text-align:center;color:var(--muted)}
.note{font-size:12px;color:var(--muted);margin:0}
/* login */
.login{max-width:360px;margin:12vh auto;background:var(--card);border-radius:28px;padding:32px;box-shadow:var(--shadow);display:flex;flex-direction:column;gap:12px}
.login h1{margin:0 0 6px;font-size:24px}
.login input{font:inherit;height:44px;padding:0 14px;border-radius:14px;border:1px solid var(--line);background:var(--soft)}
.login button{height:44px;border:0;border-radius:14px;background:var(--blue);color:#fff;font-weight:600;font-size:15px;cursor:pointer}
.err{color:#e11d48;margin:0}
.side .ico svg{width:20px;height:20px}
.pill.add{background:var(--text);color:#fff;border-color:var(--text)}
button.pill{font:inherit;cursor:pointer}
.pill.danger{color:#e11d48;border-color:#fecdd3;background:#fff1f2}
.addform{display:flex;gap:12px;flex-wrap:wrap;align-items:flex-end}
.addform label{display:flex;flex-direction:column;gap:6px;font-size:12px;color:var(--muted);flex:1;min-width:180px}
.addform input{font:inherit;height:42px;padding:0 14px;border-radius:14px;border:1px solid var(--line);background:var(--soft);color:var(--text)}
.addform input:focus{outline:2px solid var(--blue-soft);border-color:var(--blue)}
button.primary{height:42px;padding:0 18px;border:0;border-radius:14px;background:var(--blue);color:#fff;font:inherit;font-weight:600;display:inline-flex;align-items:center;gap:8px;cursor:pointer}
button.primary svg{width:16px;height:16px}
.card .note{margin-top:12px}
.list{display:flex;flex-direction:column;gap:10px}
.emp{display:flex;align-items:center;gap:14px;border:1px solid var(--line);border-radius:18px;padding:12px 14px;flex-wrap:wrap}
.emp.gone{opacity:.55}
.emp .info{flex:1;min-width:180px}.emp .info b{display:block;font-size:15px}
.status{display:inline-flex;align-items:center;gap:6px;padding:4px 10px;border-radius:999px;font-size:12px;font-weight:500}
.status.on{background:#dcfce7;color:#15803d}.status.on::before{content:"";width:7px;height:7px;border-radius:50%;background:#22c55e}
.status.off{background:var(--soft);color:var(--muted)}
details.actions summary{list-style:none;cursor:pointer;height:36px}
details.actions summary::-webkit-details-marker{display:none}
details.actions[open]{flex-basis:100%}
.menu{display:flex;flex-direction:column;gap:10px;margin-top:12px;padding-top:12px;border-top:1px solid var(--line)}
.menu form{margin:0}
.done{border:1px solid #bbf7d0;background:linear-gradient(#ffffff,#f0fdf4)}
.done h2{font-size:22px}.done h3{font-size:16px;margin:18px 0 6px}
.code{display:flex;align-items:center;gap:10px;flex-wrap:wrap;background:var(--soft);border-radius:14px;padding:10px 12px}
.code code{font:600 15px ui-monospace,SFMono-Regular,Menlo,monospace;letter-spacing:.02em;word-break:break-all;flex:1}
.steps{padding-left:20px;line-height:1.7}
pre{background:#0f172a;color:#e2e8f0;border-radius:12px;padding:12px 14px;overflow-x:auto;font-size:12.5px;line-height:1.6}
.policy{display:flex;flex-direction:column;gap:14px}
.policy-group{display:flex;flex-direction:column;gap:8px;font-size:13px}
.chips{display:flex;flex-wrap:wrap;gap:8px}
.chip{display:inline-flex;align-items:center;gap:6px;padding:7px 12px;border-radius:999px;border:1px solid var(--line);background:var(--soft);font-size:13px;cursor:pointer}
.chip input{accent-color:var(--blue)}
