// Coco (Gradii): src-tauri/src/gradii's reports → the island. The picture of the
// day (`gradii`) redraws the cards; a reminder (`gradii-prompt`) opens the punch
// card when nothing else is in the island, as PunchClock.prompt does on the Mac;
// a company announcement lights the pill.

import { onEvent } from "../core/bridge";
import { Gradii, GradiiBridge, GradiiHooks, GRADII_ID, type GradiiView, type Moment } from "../core/gradii";
import type { BotEmoteName, IslandViewName } from "../core/layout";
import { Sound } from "../core/sound";
import { State } from "../core/state";
import { openLeaves, openPunch, type GradiiHost } from "../views/gradii";

export interface GradiiIslandHost {
  alert(view: IslandViewName): void;
  reveal(): void;
  emote(name: BotEmoteName): void;
  collapse(): void;
}

function apply(view: GradiiView) {
  Gradii.view = view;
  State.notify();
}

/** Something else is in the island: an approval, a question, the greeting, a card open. */
function busy(): boolean {
  return State.pendingApproval != null || State.mode === "expanded" || State.view === "greeting" || State.paused;
}

function host(island: GradiiIslandHost): GradiiHost {
  return {
    setView: (v) => island.alert(v),
    collapse: () => island.collapse(),
    keyboard: () => {},
    holdOpen: () => {},
    openSettings: () => void GradiiBridge.openSettings(),
    emote: (n) => island.emote(n),
  };
}

export function registerGradiiHandlers(island: GradiiIslandHost) {
  GradiiHooks.emote = (name) => island.emote(name);
  void onEvent<GradiiView>("gradii", apply);
  void GradiiBridge.state().then((v) => {
    if (v) apply(v);
  });

  void onEvent<Moment>("gradii-prompt", (moment) => {
    if (busy()) return;
    if (State.tasks.some((t) => t.id === GRADII_ID)) State.setFocus(GRADII_ID);
    openPunch(host(island), moment);
    island.emote(moment === "lunch" ? "love" : moment === "evening" ? "yawn" : "wink");
    Sound.play(moment === "evening" ? "yawn" : "greet");
  });

  void onEvent<string>("gradii-announcement", () => {
    if (State.paused) return;
    const task = State.tasks.find((t) => t.id === GRADII_ID);
    if (task && State.focusId !== GRADII_ID) task.pillBadge = "finished";
    island.emote("surprised");
    Sound.play("pop");
    island.reveal();
    State.notify();
  });

  // Worked time on the cards moves once a minute, and only while one is on screen.
  window.setInterval(() => {
    if (State.mode !== "expanded") return;
    const v = State.view;
    if (v === "punch" || v === "leave" || (v === "overview" && State.focusTask?.id === GRADII_ID)) State.notify();
  }, 60_000);
}

/** The tray's "Punch in / out…" and "Leaves…". */
export function gradiiFromTray(island: GradiiIslandHost, what: "punch" | "leaves") {
  if (what === "punch") openPunch(host(island), "manual");
  else openLeaves(host(island));
}
