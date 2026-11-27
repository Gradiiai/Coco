// Coco (Gradii): the Gradii HR card in the overview, the leaves view and the
// punch view — DOM ports of GradiiHRCardView, LeaveCardView and PunchCardView.
// Same layout as the other cards: Mochi on the left, the content from 108/116 px.
//
// Built once and synced in place; a part is rebuilt only when what it shows
// changes, so a click between mouse-down and mouse-up is never swallowed and
// the apply form keeps what is typed in it.

import { h, clear, dot } from "./dom";
import { washRGBA, type BotEmoteName, type IslandViewName } from "../core/layout";
import { Sound } from "../core/sound";
import {
  GRADII_COLOR, Gradii, GradiiBridge, clock, duration, isoDay, isPunchedIn, leaveSummary, longWeekend,
  momentText, parseIso, requestRange, shortLeaveName, statusChip, untilText, upcomingHolidays,
  type DayType, type LeaveTab, type Moment,
} from "../core/gradii";
import type { ViewHost } from "./views";
import { t } from "../i18n/i18n";
import { State } from "../core/state";

export interface GradiiHost {
  setView(view: IslandViewName): void;
  collapse(): void;
  keyboard(on: boolean): void;
  holdOpen(on: boolean): void;
  openSettings(): void;
  emote(name: BotEmoteName): void;
}

function btn(label: string, kind: "primary" | "secondary", onClick: () => void, disabled = false): HTMLButtonElement {
  const b = h("button", { class: `btn ${kind}`, onclick: onClick }, h("span", { text: label })) as HTMLButtonElement;
  if (disabled) {
    b.disabled = true;
    b.classList.add("off");
  }
  return b;
}

function smallBtn(label: string, filled: boolean, onClick: () => void): HTMLButtonElement {
  const b = h("button", { class: filled ? "hr-small filled" : "hr-small", onclick: onClick, text: label }) as HTMLButtonElement;
  if (filled) b.style.background = GRADII_COLOR;
  return b;
}

/** Rebuilds `el` only when `key` differs from the last one. */
function keyed() {
  let last = "";
  return (key: string, el: HTMLElement, make: () => (Node | null)[]) => {
    if (key === last) return;
    last = key;
    clear(el);
    for (const n of make()) if (n) el.append(n);
  };
}

/** Opens the leaves view, on its balances or straight on the form. */
export function openLeaves(host: GradiiHost, apply = false) {
  Gradii.confirmingCancel = null;
  if (apply) startApply();
  else Gradii.page = { kind: "balances" };
  host.setView("leave");
  host.emote("happy");
  Sound.play("open");
  void GradiiBridge.refresh(false);
}

/** Opens the punch card by hand (the card's button, the tray). */
export function openPunch(host: GradiiHost, moment: Moment = "manual") {
  Gradii.moment = moment;
  Gradii.phase = { kind: "ask" };
  host.setView("punch");
}

function startApply() {
  const v = Gradii.view;
  const tomorrow = new Date();
  tomorrow.setDate(tomorrow.getDate() + 1);
  const f = Gradii.form;
  f.day = "full";
  f.secondHalf = false;
  f.from = isoDay(tomorrow);
  f.to = f.from;
  f.reason = "";
  if (!f.typeId || !v.hr.types.some((t) => t.id === f.typeId)) f.typeId = v.hr.types[0]?.id ?? "";
  Gradii.page = { kind: "apply" };
}

// ── The overview's card (the pill focused) ────────────────────────────────────

export function buildGradiiCard(host: GradiiHost): { el: HTMLElement; sync(): void } {
  const headLine = h("span", { class: "hr-head-line" });
  const spinner = h("i", { class: "hr-spinner" });
  const head = h("div", { class: "int-head hr-head" }, dot(GRADII_COLOR, 7), h("b", { text: "Gradii HR" }), headLine, spinner);
  const notice = h("div", { class: "hr-notice" });
  const today = h("div", { class: "hr-today" });
  const leaves = h("div", { class: "hr-leaves" });
  const el = h("div", { class: "int-card hr-card" }, head, notice, today, leaves);
  const rebuildNotice = keyed();
  const rebuildToday = keyed();
  const rebuildLeaves = keyed();

  function punchLine(): string {
    const p = Gradii.view.punch;
    if (p.punchedOut != null) return `Punched out at ${clock(p.punchedOut)}`;
    if (p.punchedIn != null) return `Punched in at ${clock(p.punchedIn)}` + (p.place ? ` · ${p.place}` : "");
    // Not punched in yet: the next holiday, when it is within two weeks.
    const next = upcomingHolidays()[0];
    if (next && next.day.getTime() - Date.now() < 14 * 86_400_000) return `🎉 Holiday ${untilText(next.day)} · ${next.name}`;
    return "";
  }

  return {
    el,
    sync() {
      const v = Gradii.view;
      const p = v.punch;
      headLine.textContent = punchLine();
      spinner.style.display = v.hr.loading || p.busy ? "" : "none";

      const note = v.updateRequired
        ? `Gradii needs Coco ${v.updateRequired} or later on this laptop. Ask your admin for the update.`
        : v.announcement ?? "";
      rebuildNotice(note, notice, () => {
        if (!note) return [];
        const close = v.updateRequired ? null : h("button", { class: "hr-x", text: "✕", onclick: () => void GradiiBridge.dismissAnnouncement() });
        return [h("span", { text: (v.updateRequired ? "⚠️ " : "📣 ") + note }), close];
      });
      notice.style.display = note ? "" : "none";

      const minute = Math.floor(Date.now() / 60_000);
      rebuildToday(`${minute}|${p.punchedIn}|${p.punchedOut}|${p.available}|${p.busy}|${v.linked}`, today, () => {
        const worked = p.punchedIn != null ? duration((p.punchedOut ?? Date.now()) - p.punchedIn) : null;
        const big = h("span", { class: worked ? "hr-big" : "hr-big small", text: worked ?? "Not punched in yet" });
        let action: HTMLElement | null = null;
        if (!v.linked) action = smallBtn("Set up punch", false, () => host.openSettings());
        else if (p.punchedOut == null) action = smallBtn(isPunchedIn(v) ? "Punch out" : "Punch in", true, () => openPunch(host));
        return [big, h("span", { class: "hr-gap" }), action];
      });

      rebuildLeaves(`${leaveSummary(v)}|${v.hr.account}`, leaves, () => {
        const summary = h("span", { class: "hr-summary", text: leaveSummary(v) });
        if (v.hr.account) summary.addEventListener("click", () => openLeaves(host));
        const action = v.hr.account
          ? smallBtn("Apply", false, () => openLeaves(host, true))
          : smallBtn("Sign in", false, () => host.openSettings());
        return [summary, action];
      });
    },
  };
}

// ── The leaves view ───────────────────────────────────────────────────────────

export function buildLeaveView(host: GradiiHost): ViewHost {
  const title = h("div", { class: "hr-title" });
  const tabs = h("div", { class: "hr-tabs" });
  const top = h("div", { class: "hr-top" }, title, tabs);
  const body = h("div", { class: "hr-body" });
  const row = h("div", { class: "actions" });
  const stack = h("div", { class: "stack hr-stack" }, top, body, row);
  const card = h("div", { class: "card wash" }, stack);
  const el = h("div", { class: "view" }, card);
  const rebuildTabs = keyed();
  const rebuildBody = keyed();
  const rebuildRow = keyed();
  let typing = false;

  function setTyping(on: boolean) {
    if (on === typing) return;
    typing = on;
    host.keyboard(on);
    host.holdOpen(on);
  }

  // The form takes the keyboard from the first click; leaving the view any other
  // way (Esc, another pill, the island folding) gives it back.
  body.addEventListener("pointerdown", () => {
    if (Gradii.page.kind === "apply") setTyping(true);
  });
  State.subscribe(() => {
    if (typing && (State.view !== "leave" || State.mode !== "expanded")) setTyping(false);
  });

  function close() {
    setTyping(false);
    Gradii.page = { kind: "balances" };
    host.collapse();
  }

  function tabTitle(t: LeaveTab): string {
    if (t === "punch") return "Punch";
    if (t === "balance") return "Balance";
    if (t === "holidays") return "Holidays";
    const pending = Gradii.view.hr.requests.filter((r) => r.status.startsWith("PENDING")).length;
    return pending > 0 ? `Requests ${pending}` : "Requests";
  }

  function line(text: string): HTMLElement {
    return h("div", { class: "sub hr-line", text });
  }

  /** The Punch tab: today's hours, in/out times and the day bar (in and out as often as needed). */
  function punchBody(): Node[] {
    const v = Gradii.view;
    const p = v.punch;
    if (!v.linked) return [line("Add your company setup code in Settings → Integrations to punch in from here.")];
    const worked = p.punchedIn != null ? (p.punchedOut ?? Date.now()) - p.punchedIn : null;
    const state = p.punchedOut != null ? `Punched out at ${clock(p.punchedOut)}`
      : p.punchedIn != null ? `Punched in at ${clock(p.punchedIn)}${p.place ? ` · ${p.place}` : ""}` : "";
    const top = h("div", { class: "hr-punch-top" },
      h("span", { class: worked != null ? "hr-big" : "hr-big small", text: worked != null ? duration(worked) : "Not punched in yet" }),
      h("span", { class: "hr-punch-state", text: state }));
    const out: Node[] = [top];
    if (worked != null) {
      out.push(h("div", { class: "hr-day-track", style: "max-width:420px" },
        h("i", { style: `width:${Math.max(3, Math.min(100, (worked / (9 * 3600_000)) * 100))}%` })));
    }
    const msg = punchMessage ?? p.error;
    if (msg) out.push(line(msg));
    return out;
  }

  let punchMessage: string | null = null;
  async function doPunch() {
    const punchIn = !isPunchedIn();
    punchMessage = null;
    const res = await GradiiBridge.punch(punchIn);
    punchMessage = res?.message ?? "Couldn't reach HR. Try again in a moment";
    host.emote(res?.ok ? (punchIn ? "happy" : "proud") : "annoyed");
    Sound.play(res?.ok ? (punchIn ? "approve" : "proud") : "error");
    sync();
  }

  function balances(): HTMLElement {
    const grid = h("div", { class: "hr-grid" });
    for (const b of Gradii.view.hr.balances.slice(0, 9)) {
      grid.append(h("div", { class: "hr-chip" }, h("b", { text: b.days }), h("span", { text: b.name, title: b.name })));
    }
    return grid;
  }

  function requests(): HTMLElement {
    const list = Gradii.view.hr.requests;
    if (list.length === 0) return line("No leave requests yet.");
    const box = h("div", { class: "hr-list" });
    for (const r of list.slice(0, 12)) {
      const chip = statusChip(r.status);
      const status = h("span", { class: "hr-status", text: chip.label, style: `color:${chip.color};background:${chip.color}24` });
      const cells: Node[] = [
        h("div", { class: "hr-row-text" }, h("b", { text: r.type }), h("span", { text: requestRange(r) })),
        status,
      ];
      if (r.cancelId) {
        if (Gradii.confirmingCancel === r.id) {
          cells.push(h("button", {
            class: "hr-small danger",
            text: "Confirm",
            onclick: async () => {
              const res = await GradiiBridge.cancel(r.cancelId!);
              Gradii.confirmingCancel = null;
              Gradii.page = { kind: "result", ok: res?.ok ?? false, message: res?.message ?? "Couldn't reach HR. Try again in a moment" };
              sync();
            },
          }));
        } else {
          cells.push(h("button", { class: "hr-small", text: t("Cancel"), onclick: () => { Gradii.confirmingCancel = r.id; sync(); } }));
        }
      }
      box.append(h("div", { class: "hr-row" }, ...cells));
    }
    return box;
  }

  function holidays(): HTMLElement {
    const list = upcomingHolidays();
    if (list.length === 0) return line("No more holidays listed this year.");
    const box = h("div", { class: "hr-list" });
    for (const d of list.slice(0, 10)) {
      const day = d.day;
      const cal = h("div", { class: "hr-cal" },
        h("b", { text: String(day.getDate()) }),
        h("span", { text: day.toLocaleDateString([], { month: "short" }).toUpperCase() }));
      const detail = [day.toLocaleDateString([], { weekday: "long" }), untilText(day), longWeekend(day)].filter(Boolean).join(" · ");
      const cells: Node[] = [cal, h("div", { class: "hr-row-text" }, h("b", { text: d.name }), h("span", { text: detail }))];
      if (d.optional) cells.push(h("span", { class: "hr-status", text: "Optional", style: "color:#8E939C;background:rgba(255,255,255,0.08)" }));
      box.append(h("div", { class: "hr-row" }, ...cells));
    }
    return box;
  }

  function applyForm(): Node[] {
    const v = Gradii.view;
    const f = Gradii.form;
    const select = h("select", { class: "hr-input hr-select" }) as HTMLSelectElement;
    for (const t of v.hr.types) {
      const left = v.hr.balances.find((b) => b.name.toLowerCase() === t.name.toLowerCase());
      const o = h("option", { value: t.id, text: t.name + (left ? ` (${left.days} left)` : "") }) as HTMLOptionElement;
      if (t.id === f.typeId) o.selected = true;
      select.append(o);
    }
    select.addEventListener("change", () => { f.typeId = select.value; summaryRow(); });
    select.addEventListener("focus", () => setTyping(true));

    const seg = h("div", { class: "hr-seg" });
    const days: [DayType, string][] = [["full", "Full day"], ["half", "Half day"], ["multiple", "Several days"]];
    for (const [d, label] of days) {
      seg.append(h("button", {
        class: f.day === d ? "on" : "",
        text: label,
        onclick: () => { f.day = d; if (f.to < f.from) f.to = f.from; sync(); },
      }));
    }

    const from = h("input", { class: "hr-input hr-date", type: "date", value: f.from }) as HTMLInputElement;
    from.addEventListener("focus", () => setTyping(true));
    from.addEventListener("change", () => {
      f.from = from.value || f.from;
      if (f.to < f.from) f.to = f.from;
      to.min = f.from;
      if (to.value < f.from) to.value = f.from;
      quick();
      summaryRow();
    });
    const to = h("input", { class: "hr-input hr-date", type: "date", value: f.to, min: f.from }) as HTMLInputElement;
    to.addEventListener("focus", () => setTyping(true));
    to.addEventListener("change", () => { f.to = to.value || f.from; summaryRow(); });
    const half = h("select", { class: "hr-input" }) as HTMLSelectElement;
    half.append(h("option", { value: "first", text: "First half" }), h("option", { value: "second", text: "Second half" }));
    half.value = f.secondHalf ? "second" : "first";
    half.addEventListener("change", () => { f.secondHalf = half.value === "second"; });
    half.addEventListener("focus", () => setTyping(true));

    const quickBox = h("span", { class: "hr-quick" });
    function quick() {
      clear(quickBox);
      for (const [label, offset] of [[t("Today"), 0], ["Tomorrow", 1]] as const) {
        const d = new Date();
        d.setDate(d.getDate() + offset);
        const iso = isoDay(d);
        quickBox.append(h("button", {
          class: f.from === iso ? "on" : "",
          text: label,
          onclick: () => { f.from = iso; from.value = iso; if (f.to < iso) { f.to = iso; to.value = iso; } quick(); summaryRow(); },
        }));
      }
    }
    quick();

    const dates = h("div", { class: "hr-form-row" }, quickBox, from);
    if (f.day === "multiple") dates.append(h("span", { class: "hr-arrow", text: "→" }), to);
    if (f.day === "half") dates.append(half);

    const reason = h("input", { class: "hr-input hr-reason", type: "text", placeholder: "Reason (your manager sees it)", value: f.reason, maxlength: "300" }) as HTMLInputElement;
    reason.addEventListener("focus", () => setTyping(true));
    reason.addEventListener("input", () => { f.reason = reason.value; rowSync(); });
    reason.addEventListener("keydown", (e) => { if (e.key === "Enter") void send(); });

    return [h("div", { class: "hr-form-row" }, select, seg), dates, reason];
  }

  const summary = h("span", { class: "hr-form-summary" });
  function summaryRow() {
    const f = Gradii.form;
    const type = Gradii.view.hr.types.find((t) => t.id === f.typeId)?.name ?? "";
    const a = parseIso(f.from);
    const b = parseIso(f.to);
    let s = type ? shortLeaveName(type) : "";
    if (a) {
      const fmt = (d: Date) => d.toLocaleDateString([], { weekday: "short", day: "numeric", month: "short" });
      if (f.day === "multiple" && b && b > a) {
        const n = Math.round((b.getTime() - a.getTime()) / 86_400_000) + 1;
        s += ` · ${fmt(a)} → ${fmt(b)} · ${n} days`;
      } else {
        s += ` · ${fmt(a)}${f.day === "half" ? " · Half day" : ""}`;
      }
    }
    summary.textContent = s;
  }

  async function send() {
    const f = Gradii.form;
    if (!f.typeId || !f.reason.trim() || Gradii.view.hr.loading) return;
    const res = await GradiiBridge.apply({
      typeId: f.typeId,
      from: f.from,
      to: f.day === "multiple" ? f.to : f.from,
      day: f.day,
      secondHalf: f.secondHalf,
      reason: f.reason,
    });
    setTyping(false);
    const ok = res?.ok ?? false;
    Gradii.page = { kind: "result", ok, message: res?.message ?? "Couldn't reach HR. Try again in a moment" };
    host.emote(ok ? "proud" : "annoyed");
    Sound.play(ok ? "approve" : "error");
    sync();
  }

  function rowSync() {
    const v = Gradii.view;
    const page = Gradii.page;
    const f = Gradii.form;
    const canSend = !!f.typeId && f.reason.trim().length > 0 && !v.hr.loading;
    rebuildRow(`${page.kind}|${Gradii.tab}|${v.linked}|${isPunchedIn(v)}|${v.punch.busy}|${!!v.hr.account}|${v.hr.types.length}|${v.hr.loading}|${canSend}|${v.hr.error != null}`, row, () => {
      if (page.kind === "apply") {
        return [
          btn(v.hr.loading ? t("Sending…") : "Apply", "primary", () => void send(), !canSend),
          btn(t("Back"), "secondary", () => { setTyping(false); Gradii.page = { kind: "balances" }; sync(); }),
          summary,
        ];
      }
      if (page.kind === "result") {
        return [
          btn(page.ok ? "See my balance" : t("Back"), "primary", () => {
            if (page.ok) { Gradii.page = { kind: "balances" }; Gradii.tab = "requests"; } else Gradii.page = { kind: "apply" };
            sync();
          }),
          btn(t("OK"), "secondary", close),
        ];
      }
      if (Gradii.tab === "punch") {
        if (!v.linked) return [btn(t("Open Settings"), "primary", () => host.openSettings()), btn(t("OK"), "secondary", close)];
        const isIn = isPunchedIn(v);
        return [
          btn(v.punch.busy ? "Punching…" : isIn ? "Punch out" : "Punch in", "primary", () => void doPunch(), v.punch.busy),
          btn(t("OK"), "secondary", close),
        ];
      }
      if (!v.hr.account) {
        return [btn(t("Open Settings"), "primary", () => host.openSettings()), btn(t("OK"), "secondary", close)];
      }
      return [
        btn("Apply leave", "primary", () => { startApply(); sync(); }, v.hr.types.length === 0),
        btn(v.hr.loading ? "Refreshing…" : t("Refresh"), "secondary", () => void GradiiBridge.refresh(true)),
        btn(t("OK"), "secondary", close),
      ];
    });
  }

  function sync() {
    const v = Gradii.view;
    const page = Gradii.page;
    if (page.kind !== "apply") setTyping(false);
    const washes = { balances: "cyan", apply: "indigo", result: page.kind === "result" && page.ok ? "green" : "red" } as const;
    card.style.setProperty("--wash", washRGBA(washes[page.kind]));
    title.textContent = page.kind === "apply" ? "Apply leave ✈️" : page.kind === "result" ? (page.ok ? "✓ Leave request sent" : "✕ Not sent")
      : Gradii.tab === "punch" ? "Gradii HR ⏱" : "Your leaves 🌴";

    const showTabs = page.kind === "balances" && (!!v.hr.account || v.linked);
    rebuildTabs(`${showTabs}|${Gradii.tab}|${tabTitle("requests")}`, tabs, () => {
      if (!showTabs) return [];
      return (["punch", "balance", "requests", "holidays"] as LeaveTab[]).map((t) =>
        h("button", { class: Gradii.tab === t ? "on" : "", text: tabTitle(t), onclick: () => { Gradii.tab = t; Gradii.confirmingCancel = null; sync(); } }));
    });

    let bodyKey: string;
    if (page.kind === "apply") bodyKey = `apply|${Gradii.form.day}|${v.hr.types.map((t) => t.id).join(",")}`;
    else if (page.kind === "result") bodyKey = `result|${page.ok}|${page.message}`;
    else if (Gradii.tab === "punch") bodyKey = `punch|${Math.floor(Date.now() / 60_000)}|${JSON.stringify(v.punch)}|${v.linked}|${punchMessage}`;
    else bodyKey = `bal|${Gradii.tab}|${v.hr.account}|${v.hr.loading}|${v.hr.error}|${Gradii.confirmingCancel}|${JSON.stringify([v.hr.balances, v.hr.requests, v.hr.holidays])}`;
    rebuildBody(bodyKey, body, () => {
      if (page.kind === "apply") return applyForm();
      if (page.kind === "result") {
        return [
          line(page.message),
          line(page.ok ? "You'll see it in hr.gradii.ai under My Leaves." : "Change the dates or the leave type, then try again."),
        ];
      }
      if (Gradii.tab === "punch") return punchBody();
      if (!v.hr.account) return [line("Sign in to Gradii HR in Settings → Integrations to see your leaves.")];
      if (v.hr.balances.length === 0) {
        return [line(v.hr.loading ? "Reading your balances on Gradii HR…" : v.hr.error ?? "No leave balance on Gradii HR yet.")];
      }
      const content = Gradii.tab === "balance" ? balances() : Gradii.tab === "requests" ? requests() : holidays();
      return [v.hr.error ? line(v.hr.error) : null, content];
    });
    summaryRow();
    rowSync();
  }

  return {
    el,
    sync,
    focus() {
      sync();
    },
  };
}

// ── The punch view (good morning, lunch time, done for the day) ───────────────

export function buildPunchView(host: GradiiHost): ViewHost {
  const title = h("div", { class: "title one-line" });
  const line = h("div", { class: "sub hr-line" });
  const bar = h("div", { class: "hr-day" });
  const row = h("div", { class: "actions" });
  const stack = h("div", { class: "stack" }, title, line, bar, row);
  stack.style.padding = "4px 16px 4px 116px";
  const card = h("div", { class: "card wash" }, stack);
  const el = h("div", { class: "view" }, card);
  const rebuildRow = keyed();
  const rebuildBar = keyed();
  let closeTimer: number | null = null;

  function close() {
    Gradii.phase = { kind: "ask" };
    host.collapse();
  }

  function later() {
    void GradiiBridge.later(Gradii.moment);
    close();
  }

  async function punch() {
    const punchIn = !isPunchedIn();
    Gradii.phase = { kind: "working", punchIn };
    sync();
    const res = await GradiiBridge.punch(punchIn);
    if (res?.ok) {
      Gradii.phase = { kind: "done", punchIn, line: res.message };
      host.emote(punchIn ? "happy" : "proud");
      Sound.play(punchIn ? "approve" : "proud");
      if (closeTimer != null) window.clearTimeout(closeTimer);
      closeTimer = window.setTimeout(() => {
        closeTimer = null;
        if (Gradii.phase.kind === "done") close();
      }, 5000);
    } else {
      Gradii.phase = { kind: "oops", message: res?.message ?? "Couldn't reach HR. Try again in a moment" };
      host.emote("annoyed");
      Sound.play("error");
    }
    sync();
  }

  function emoji(): string {
    if (Gradii.moment === "lunch") return "🍱";
    if (Gradii.moment === "evening") return "🌙";
    const hour = new Date().getHours();
    return hour < 12 ? "☀️" : hour < 17 ? "👋" : "🌙";
  }

  function sync() {
    const v = Gradii.view;
    const p = v.punch;
    const phase = Gradii.phase;
    const m = Gradii.moment;
    const text = momentText(m, v);
    const wash = phase.kind === "done" ? "green" : phase.kind === "oops" ? "red" : phase.kind === "working" ? "cyan"
      : m === "morning" ? "amber" : m === "lunch" ? "pink" : m === "evening" ? "indigo" : "cyan";
    card.style.setProperty("--wash", washRGBA(wash));

    switch (phase.kind) {
      case "working":
        title.textContent = `${text.title} ${emoji()}`;
        line.textContent = phase.punchIn ? "Punching in…" : "Punching out…";
        break;
      case "done":
        title.textContent = `✓ ${phase.line}`;
        line.textContent = phase.punchIn ? "Have a great day!" : "Well done today. See you tomorrow!";
        break;
      case "oops":
        title.textContent = phase.message;
        line.textContent = "Check the internet connection, then try again.";
        break;
      case "ask":
        title.textContent = `${text.title} ${emoji()}`;
        line.textContent = v.linked ? text.body : "Add your company setup code in Settings → Integrations to punch in from here.";
        break;
    }

    const minute = Math.floor(Date.now() / 60_000);
    const showBar = p.punchedIn != null && !(phase.kind === "ask" && m === "morning");
    rebuildBar(`${showBar}|${minute}|${p.punchedIn}|${p.punchedOut}|${p.place}`, bar, () => {
      if (!showBar || p.punchedIn == null) return [];
      const worked = (p.punchedOut ?? Date.now()) - p.punchedIn;
      const fill = h("i", { style: `width:${Math.max(3, Math.min(100, (worked / (9 * 3600_000)) * 100))}%` });
      return [
        h("div", { class: "hr-day-track" }, fill),
        h("div", { class: "hr-day-text" },
          h("span", { text: `Punched in at ${clock(p.punchedIn)}${p.punchedOut != null ? ` → ${clock(p.punchedOut)}` : ""}` }),
          h("span", { text: duration(worked) + (p.place ? `  ·  📍 ${p.place}` : "") })),
      ];
    });
    bar.style.display = showBar ? "" : "none";

    const isIn = isPunchedIn(v);
    rebuildRow(`${phase.kind}|${m}|${isIn}|${p.punchedOut != null}|${v.linked}`, row, () => {
      if (phase.kind === "working" || phase.kind === "done") return [];
      if (phase.kind === "oops") return [btn("Try again", "primary", () => void punch()), btn(t("OK"), "secondary", close)];
      if (!v.linked) return [btn(t("Open Settings"), "primary", () => host.openSettings()), btn(t("OK"), "secondary", close)];
      switch (m) {
        case "morning":
          return [btn("Punch in", "primary", () => void punch()), btn(t("Later"), "secondary", later)];
        case "lunch":
          return [btn("Enjoy lunch", "primary", close)];
        case "evening":
          return [btn("Punch out", "primary", () => void punch()), btn("Not yet", "secondary", later)];
        case "manual":
          return [
            p.punchedOut == null ? btn(isIn ? "Punch out" : "Punch in", "primary", () => void punch()) : null,
            btn(t("OK"), "secondary", close),
          ].filter((b): b is HTMLButtonElement => b != null);
      }
    });
  }

  return { el, sync };
}
