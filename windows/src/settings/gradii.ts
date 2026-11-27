// Coco (Gradii): Settings → Integrations → Gradii — port of GradiiHRAccountBox
// and WorkTrackingBox. Two sign-ins, both kept in the Credential Manager:
// the employee's hr.gradii.ai account (leaves) and their coco.gradii.ai setup
// code (punch, work tracking, company policy). What work tracking records is
// shown here, to the employee, first.

import { h, clear } from "../views/dom";
import { onEvent } from "../core/bridge";
import { Gradii, GradiiBridge, clock, duration, type GradiiView } from "../core/gradii";

function hours(seconds: number): string {
  return duration(seconds * 1000);
}

function top(items: Record<string, number>): string {
  return Object.entries(items)
    .sort((a, b) => b[1] - a[1])
    .slice(0, 5)
    .map(([k, v]) => `${k} ${hours(v)}`)
    .join(" · ");
}

function message(el: HTMLElement, text: string | null, ok = false) {
  el.textContent = text ?? "";
  el.style.color = ok ? "#22c55e" : "#f4505e";
  el.style.display = text ? "" : "none";
}

let listening = false;
const redraws = new Set<() => void>();

export function gradiiSection(): HTMLElement {
  const hrBox = h("div", { style: "display:flex;flex-direction:column;gap:6px" });
  const companyBox = h("div", { style: "display:flex;flex-direction:column;gap:6px" });
  const workBox = h("div", { style: "display:flex;flex-direction:column;gap:4px" });
  const section = h(
    "section",
    {},
    h("h2", {}, h("span", { text: "Gradii" })),
    h("div", { class: "hint", text: "Your leaves and your punch, from the island. Nothing is applied, cancelled or punched without your click." }),
    h("h3", { style: "margin:12px 0 4px;font-size:12.5px", text: "Gradii HR" }),
    hrBox,
    h("h3", { style: "margin:14px 0 4px;font-size:12.5px", text: "Company (coco.gradii.ai)" }),
    companyBox,
    workBox,
  );

  let hrError: string | null = null;
  let companyError: string | null = null;
  let punchLine: string | null = null;
  let busy = false;

  function drawHr(v: GradiiView) {
    clear(hrBox);
    hrBox.append(h("div", {
      class: "hint",
      text: "Sign in with your hr.gradii.ai username and password to see your leave balance and apply for leave from the island. They stay in Windows Credential Manager. hr.gradii.ai allows one session per person, so signing in here signs you out in your browser. Every request still goes to your manager.",
    }));
    const err = h("div", { class: "hint" });
    if (v.hr.account) {
      const leaves = h("button", { text: "Refresh leaves" });
      leaves.addEventListener("click", () => void GradiiBridge.refresh(true));
      const out = h("button", { text: "Sign out" });
      out.addEventListener("click", async () => {
        const next = await GradiiBridge.signOut();
        if (next) Gradii.view = next;
        redraw();
      });
      const state = v.hr.loading ? "Reading your leaves…" : v.hr.balances.length ? `${v.hr.balances.length} leave balances read` : "";
      hrBox.append(h("div", { class: "row" },
        h("span", { style: "font-size:12.5px;font-weight:600", text: `✓ Signed in as ${v.hr.account}` }),
        h("span", { class: "hint", style: "flex:1 1 auto", text: state }),
        leaves, out));
      hrBox.append(err);
      message(err, v.hr.error);
      return;
    }
    const user = h("input", { type: "text", placeholder: "Username", autocomplete: "off", spellcheck: "false", style: "flex:1 1 auto;min-width:0;max-width:200px" }) as HTMLInputElement;
    const pass = h("input", { type: "password", placeholder: "Password", autocomplete: "off", style: "flex:1 1 auto;min-width:0;max-width:200px" }) as HTMLInputElement;
    const go = h("button", { text: busy ? "Signing in…" : "Sign in" }) as HTMLButtonElement;
    go.disabled = busy;
    const signIn = async () => {
      if (busy || !user.value.trim() || !pass.value) return;
      busy = true;
      hrError = null;
      go.textContent = "Signing in…";
      go.disabled = true;
      try {
        const next = await GradiiBridge.signIn(user.value, pass.value);
        Gradii.view = next;
        hrError = next.hr.error;
      } catch (e) {
        hrError = String(e);
      }
      busy = false;
      pass.value = "";
      redraw();
    };
    go.addEventListener("click", () => void signIn());
    pass.addEventListener("keydown", (e) => { if (e.key === "Enter") void signIn(); });
    hrBox.append(h("div", { class: "row" }, user, pass, go), err);
    message(err, hrError);
  }

  function drawCompany(v: GradiiView) {
    clear(companyBox);
    const err = h("div", { class: "hint" });
    if (!v.linked) {
      companyBox.append(h("div", {
        class: "hint",
        text: "Paste the setup code your admin made for you on coco.gradii.ai (Employees → Add employee). It turns on punch in / out from the island, the morning and evening reminders and work tracking, and starts Coco when you sign in to Windows.",
      }));
      const code = h("input", { type: "password", placeholder: "Setup code", autocomplete: "off", spellcheck: "false", style: "flex:1 1 auto;min-width:0;max-width:320px" }) as HTMLInputElement;
      const link = h("button", { text: "Link this computer" }) as HTMLButtonElement;
      const doLink = async () => {
        if (!code.value.trim()) return;
        link.disabled = true;
        link.textContent = "Checking…";
        try {
          Gradii.view = await GradiiBridge.link(code.value);
          companyError = null;
        } catch (e) {
          companyError = String(e);
        }
        redraw();
      };
      link.addEventListener("click", () => void doLink());
      code.addEventListener("keydown", (e) => { if (e.key === "Enter") void doLink(); });
      companyBox.append(h("div", { class: "row" }, code, link), err);
      message(err, companyError);
      return;
    }

    const p = v.punch;
    const isIn = p.punchedIn != null && p.punchedOut == null;
    const status = p.punchedOut != null
      ? `Punched out at ${clock(p.punchedOut)}`
      : p.punchedIn != null
        ? `Punched in at ${clock(p.punchedIn)}${p.place ? ` · ${p.place}` : ""}`
        : "Not punched in yet";
    const row = h("div", { class: "row" },
      h("span", { style: "font-size:12.5px;font-weight:600;flex:1 1 auto", text: `✓ Linked to Gradii · ${status}` }));
    if (p.punchedOut == null) {
      const b = h("button", { text: p.busy ? "Punching…" : isIn ? "Punch out" : "Punch in" }) as HTMLButtonElement;
      b.disabled = p.busy;
      b.addEventListener("click", async () => {
        b.disabled = true;
        const res = await GradiiBridge.punch(!isIn);
        punchLine = res?.message ?? null;
        redraw();
      });
      row.append(b);
    }
    const unlink = h("button", { text: "Unlink" });
    let armed = false;
    unlink.addEventListener("click", async () => {
      // A second click confirms: punch and work tracking stop until a code is entered again.
      if (!armed) {
        armed = true;
        unlink.textContent = "Click again to unlink";
        window.setTimeout(() => { armed = false; unlink.textContent = "Unlink"; }, 4000);
        return;
      }
      const next = await GradiiBridge.unlink();
      if (next) Gradii.view = next;
      punchLine = null;
      redraw();
    });
    row.append(unlink);
    companyBox.append(row);
    const line = punchLine ?? p.error;
    if (line) companyBox.append(h("div", { class: "hint", text: line }));
    if (v.updateRequired) {
      companyBox.append(h("div", { class: "hint", style: "color:#f5a524", text: `Gradii needs Coco ${v.updateRequired} or later on this laptop. Ask your admin for the update.` }));
    }
  }

  function drawWork(v: GradiiView) {
    clear(workBox);
    if (!v.linked) return;
    const t = v.today;
    workBox.append(
      h("h3", { style: "margin:14px 0 2px;font-size:12.5px", text: "Work tracking" }),
      h("div", {
        class: "hint",
        text: v.tracking
          ? "Turned on by your company, with your consent. Only totals are kept: active hours, time per app and meeting time. No screenshots, keystrokes, window titles, websites or page contents."
          : "Turned off by your company's policy: nothing is recorded or sent.",
      }),
    );
    if (!v.tracking) return;
    workBox.append(h("div", { style: "font-size:12px;font-weight:500", text: `Active today: ${hours(t.activeSeconds)}  ·  Meetings: ${hours(t.meetingSeconds)}` }));
    if (Object.keys(t.apps).length) workBox.append(h("div", { class: "hint", text: `Apps: ${top(t.apps)}` }));
    if (v.lastUpload) workBox.append(h("div", { class: "hint", text: `Last sent to the company dashboard at ${clock(v.lastUpload)}` }));
  }

  let shown = false;
  function redraw() {
    // A page switch drops this section: it stops listening once it is gone.
    if (section.isConnected) shown = true;
    else if (shown) {
      redraws.delete(redraw);
      return;
    }
    const v = Gradii.view;
    drawHr(v);
    drawCompany(v);
    drawWork(v);
  }
  redraws.add(redraw);

  if (!listening) {
    listening = true;
    void onEvent<GradiiView>("gradii", (v) => {
      Gradii.view = v;
      for (const r of [...redraws]) r();
    });
  }
  redraw();
  // Today's totals change every 15 s on the Rust side: read them when the page opens.
  void GradiiBridge.state().then((v) => {
    if (v) {
      Gradii.view = v;
      redraw();
    }
  });
  return section;
}
