// Coco (Gradii): the Gradii HR pill's data and the calls behind its buttons —
// the page side of src-tauri/src/gradii. Port of the state the Mac keeps in
// GradiiHR, PunchClock and LeaveCardModel.

import { invoke } from "@tauri-apps/api/core";
import { IS_TAURI } from "./bridge";

export const GRADII_ID = "integration_gradiihr";
export const GRADII_COLOR = "#6366F1";

export interface Balance { name: string; days: string }
export interface LeaveType { id: string; name: string }
export interface LeaveRequest {
  id: string;
  cancelId: string | null;
  type: string;
  from: string;
  to: string;
  fromDate: string | null;
  toDate: string | null;
  duration: string;
  status: string;
}
export interface Holiday { name: string; date: string | null; raw: string; optional: boolean }

export interface DayActivity {
  day: string;
  activeSeconds: number;
  idleSeconds: number;
  meetingSeconds: number;
  apps: Record<string, number>;
  domains: Record<string, number>;
}

export interface GradiiView {
  hr: {
    account: string | null;
    loading: boolean;
    error: string | null;
    updated: number | null;
    balances: Balance[];
    types: LeaveType[];
    requests: LeaveRequest[];
    holidays: Holiday[];
  };
  punch: {
    available: boolean;
    punchedIn: number | null;
    punchedOut: number | null;
    place: string | null;
    busy: boolean;
    error: string | null;
  };
  linked: boolean;
  tracking: boolean;
  punchReminders: boolean;
  today: DayActivity;
  lastUpload: number | null;
  announcement: string | null;
  updateRequired: string | null;
  firstName: string | null;
}

export interface Outcome { ok: boolean; message: string }

export type Moment = "morning" | "lunch" | "evening" | "manual";
export type PunchPhase =
  | { kind: "ask" }
  | { kind: "working"; punchIn: boolean }
  | { kind: "done"; punchIn: boolean; line: string }
  | { kind: "oops"; message: string };
export type LeavePage = { kind: "balances" } | { kind: "apply" } | { kind: "result"; ok: boolean; message: string };
export type LeaveTab = "punch" | "balance" | "requests" | "holidays";
export type DayType = "full" | "half" | "multiple";

export const EMPTY_VIEW: GradiiView = {
  hr: { account: null, loading: false, error: null, updated: null, balances: [], types: [], requests: [], holidays: [] },
  punch: { available: false, punchedIn: null, punchedOut: null, place: null, busy: false, error: null },
  linked: false,
  tracking: true,
  punchReminders: true,
  today: { day: "", activeSeconds: 0, idleSeconds: 0, meetingSeconds: 0, apps: {}, domains: {} },
  lastUpload: null,
  announcement: null,
  updateRequired: null,
  firstName: null,
};

/** What the island's Gradii cards show, kept between redraws. */
export const Gradii = {
  view: EMPTY_VIEW as GradiiView,
  moment: "manual" as Moment,
  phase: { kind: "ask" } as PunchPhase,
  page: { kind: "balances" } as LeavePage,
  tab: "balance" as LeaveTab,
  /** The request whose Cancel was clicked once (Confirm cancels it). */
  confirmingCancel: null as string | null,
  form: { typeId: "", day: "full" as DayType, secondHalf: false, from: "", to: "", reason: "" },
};

async function call<T>(cmd: string, args?: Record<string, unknown>): Promise<T | null> {
  if (!IS_TAURI) return null;
  try {
    return await invoke<T>(cmd, args);
  } catch (err) {
    console.error(`[coco] ${cmd} failed`, err);
    return null;
  }
}

async function callOrThrow<T>(cmd: string, args?: Record<string, unknown>): Promise<T> {
  if (!IS_TAURI) throw new Error("not running inside Coco");
  return invoke<T>(cmd, args);
}

export const GradiiBridge = {
  state: () => call<GradiiView>("gradii_state"),
  signIn: (user: string, password: string) => callOrThrow<GradiiView>("gradii_hr_sign_in", { user, password }),
  signOut: () => call<GradiiView>("gradii_hr_sign_out"),
  refresh: (force: boolean) => call<GradiiView>("gradii_hr_refresh", { force }),
  apply: (leave: { typeId: string; from: string; to: string; day: DayType; secondHalf: boolean; reason: string }) =>
    call<Outcome>("gradii_hr_apply", { leave }),
  cancel: (cancelId: string) => call<Outcome>("gradii_hr_cancel", { cancelId }),
  link: (code: string) => callOrThrow<GradiiView>("gradii_company_link", { code }),
  unlink: () => call<GradiiView>("gradii_company_unlink"),
  punch: (punchIn: boolean | null) => call<Outcome>("gradii_punch", { punchIn }),
  later: (moment: Moment) => call<void>("gradii_prompt_later", { moment }),
  dismissAnnouncement: () => call<void>("gradii_dismiss_announcement"),
  /** Settings → Integrations, where both Gradii sign-ins live. */
  openSettings: () => call<void>("open_settings_window", { page: "integrations" }),
};

/** Set by island/gradii.ts: Mochi's reactions, for the views. */
export const GradiiHooks = {
  emote: (_name: import("./layout").BotEmoteName) => {},
};

// ── Text helpers (shared by the island and Settings) ──────────────────────────

/** "8h 5m", "45m". */
export function duration(ms: number): string {
  const minutes = Math.max(0, Math.floor(ms / 60_000));
  const h = Math.floor(minutes / 60);
  const m = minutes % 60;
  return h === 0 ? `${m}m` : `${h}h ${m}m`;
}

export function clock(ms: number): string {
  return new Date(ms).toLocaleTimeString([], { hour: "numeric", minute: "2-digit" });
}

export function isPunchedIn(v: GradiiView = Gradii.view): boolean {
  return v.punch.punchedIn != null && v.punch.punchedOut == null;
}

/** The pill's short label: "In · 3h 20m", "Out · 8h 40m", "Punch in". */
export function pillLabel(now = Date.now(), v: GradiiView = Gradii.view): string {
  const p = v.punch;
  if (p.punchedIn != null) {
    return `${p.punchedOut == null ? "In" : "Out"} · ${duration((p.punchedOut ?? now) - p.punchedIn)}`;
  }
  return "Punch in";
}

/** "Casual Leave" → "Casual", so three fit on one line. */
export function shortLeaveName(name: string): string {
  const words = name.split(" ").filter((w) => !["leave", "leaves"].includes(w.toLowerCase()));
  return words.length ? words.join(" ") : name;
}

/** yyyy-mm-dd → a local Date at midnight. */
export function parseIso(s: string | null): Date | null {
  if (!s) return null;
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(s);
  return m ? new Date(Number(m[1]), Number(m[2]) - 1, Number(m[3])) : null;
}

export function isoDay(d: Date): string {
  const p = (n: number) => String(n).padStart(2, "0");
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}`;
}

function startOfToday(): Date {
  const d = new Date();
  return new Date(d.getFullYear(), d.getMonth(), d.getDate());
}

/** Days from today to `d` (0 today, 1 tomorrow). */
export function daysUntil(d: Date): number {
  return Math.round((d.getTime() - startOfToday().getTime()) / 86_400_000);
}

/** "Today", "Tomorrow", "In 5 days". */
export function untilText(d: Date): string {
  const days = daysUntil(d);
  if (days === 0) return "Today";
  if (days === 1) return "Tomorrow";
  return `In ${days} days`;
}

/** Friday or Monday: a long weekend. Thursday or Tuesday: one day off makes four. */
export function longWeekend(d: Date): string | null {
  switch (d.getDay()) {
    case 5:
    case 1:
      return "Long weekend";
    case 4:
      return "Take Friday off: 4 days";
    case 2:
      return "Take Monday off: 4 days";
    default:
      return null;
  }
}

export function upcomingHolidays(v: GradiiView = Gradii.view): (Holiday & { day: Date })[] {
  const today = startOfToday().getTime();
  return v.hr.holidays
    .map((h) => ({ ...h, day: parseIso(h.date) }))
    .filter((h): h is Holiday & { day: Date } => h.day != null && h.day.getTime() >= today)
    .sort((a, b) => a.day.getTime() - b.day.getTime());
}

/** "Leaves: 6 Casual · 1 Personal": the balances you can take, or why there are none. */
export function leaveSummary(v: GradiiView = Gradii.view): string {
  if (!v.hr.account) return "Sign in to see your leaves";
  if (v.hr.balances.length === 0) return v.hr.error ?? (v.hr.loading ? "Reading your balances on Gradii HR…" : "No leave balance on Gradii HR yet.");
  const usable = v.hr.balances.filter((b) => !b.name.toLowerCase().includes("without pay") && (Number(b.days) || 0) > 0);
  if (usable.length === 0) return "No leave left to take";
  return "Leaves: " + usable.map((b) => `${b.days} ${shortLeaveName(b.name)}`).join(" · ");
}

/** "Mon 24 Nov" or "Mon 24 Nov → Wed 26 Nov · 3 days", with the half day. */
export function requestRange(r: LeaveRequest): string {
  const fmt = (d: Date) => d.toLocaleDateString([], { weekday: "short", day: "numeric", month: "short" });
  const from = parseIso(r.fromDate);
  const to = parseIso(r.toDate);
  let s = from && to && from.getTime() !== to.getTime() ? `${fmt(from)} → ${fmt(to)}` : from ? fmt(from) : r.from;
  if (r.from.startsWith("2nd Half") || r.duration === "0.5") s += " · Half day";
  const days = Number(r.duration);
  if (days > 1) s += ` · ${r.duration} days`;
  return s;
}

export function statusChip(status: string): { label: string; color: string } {
  if (status.startsWith("APPROVED")) return { label: "Approved", color: "#34D399" };
  if (status.startsWith("PENDING")) return { label: "Pending", color: "#F5A524" };
  if (status.startsWith("REJECT")) return { label: "Rejected", color: "#F4505E" };
  if (status.startsWith("CANCEL")) return { label: "Cancelled", color: "#8E939C" };
  return { label: status.charAt(0) + status.slice(1).toLowerCase(), color: "#8E939C" };
}

/** The punch card's title and line for this moment (PunchClock.title / body). */
export function momentText(m: Moment, v: GradiiView = Gradii.view, now = Date.now()): { title: string; body: string } {
  const name = v.firstName ? ` ${v.firstName}` : "";
  const p = v.punch;
  const worked = p.punchedIn != null ? duration((p.punchedOut ?? now) - p.punchedIn) : "";
  const hour = new Date(now).getHours();
  const hello = hour < 12 ? `Good morning${name}` : hour < 17 ? `Good afternoon${name}` : `Good evening${name}`;
  switch (m) {
    case "morning":
      return { title: hello, body: "Punch in on Gradii HR?" };
    case "lunch":
      return { title: "Lunch time", body: `You've worked ${worked}. Take a break and eat something.` };
    case "evening":
      return { title: "Done for the day?", body: `Punch out? You worked ${worked} today.` };
    case "manual":
      if (p.punchedOut != null) return { title: hello, body: `Day done: ${worked} worked. See you tomorrow!` };
      if (p.punchedIn != null) return { title: hello, body: `${worked} worked so far today.` };
      return { title: hello, body: "Punch in on Gradii HR?" };
  }
}
