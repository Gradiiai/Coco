# Coco for Windows (Gradii)

Coco is Gradii's build of Coucou. On Windows it adds the **Gradii HR** pill (punch in/out, leave
balances, leave requests, holidays, apply and cancel leave), the morning / lunch / evening punch
reminders, work tracking and the company policy from coco.gradii.ai. It updates itself from
coco.gradii.ai only (never from GitHub), and only installs what Gradii signed: see section 4.

## 1. Build the installer (once per version, on any Windows 10/11 PC)

1. Install the tools, once (PowerShell, then **open a new PowerShell** so they are on the PATH):

   ```powershell
   winget install OpenJS.NodeJS.LTS
   winget install Rustlang.Rustup
   winget install Microsoft.VisualStudio.2022.BuildTools --override "--wait --passive --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended"
   ```

2. Copy this repository to the PC (a zip of the folder, or `git clone`), then in its `windows\` folder:

   ```powershell
   powershell -ExecutionPolicy Bypass -File scripts\build-coco.ps1
   ```

   The first build takes 15 to 30 minutes (it downloads the Rust crates, the speech model's
   library, NSIS and WiX). It ends with the installers in `windows\release\`:

   | File | For |
   |---|---|
   | `Coco-Windows-0.6.1-setup.exe` | Employees: installs for the current user, no admin prompt |
   | `Coco-Windows-0.6.1.msi` | IT tools (Intune, Group Policy): per-machine install |

## 2. Install on an employee's laptop

1. Run `Coco-Windows-0.6.1-setup.exe`. The installer isn't code-signed yet, so Windows shows
   **"Windows protected your PC"**: click **More info**, then **Run anyway**.
2. Coco starts: Mochi appears at the top-centre of the screen, and the Coco window opens.
3. **Link the laptop to Gradii**: Coco window → **Settings → Integrations → Gradii → Company**,
   paste the employee's **setup code** (coco.gradii.ai → Employees → Add employee, or Manage →
   new code), click **Link this computer**. This turns on punch in/out, the reminders, work
   tracking (if the company policy allows it) and starts Coco at Windows sign-in. Their row on
   the dashboard fills in within 15 minutes.
4. **Gradii HR sign-in** (for leaves): same page, **Gradii HR** → their hr.gradii.ai username
   and password → **Sign in**. hr.gradii.ai allows one session per person, so this signs them out
   of hr.gradii.ai in their browser.

Both secrets stay in Windows Credential Manager (items `ai.gradii.coco`), never on disk.

## 3. Using it

| Where | What |
|---|---|
| The **Gradii HR** pill (click Mochi's island, then the pill) | Today's punch and hours, **Punch in / Punch out**, the leave balances, **Apply** |
| Click the leave line | **Your leaves**: Balance · Requests (Cancel → Confirm) · Holidays, **Apply leave** |
| Tray icon (next to the clock) | **Punch in / out…**, **Leaves…** |
| Morning (5 am to 3 pm, not Sunday) | "Good morning ☀️ Punch in on Gradii HR?" with **Punch in** / **Later** |
| Lunch (1 to 2:30 pm, after 2 h) | "Lunch time 🍱" |
| Evening (after 6 pm or 9 h worked) | "Done for the day?" with **Punch out** / **Not yet** |

Nothing is punched, applied or cancelled without a click. Reminders only show while the laptop
is in use, and never on top of something else in the island.

## 4. Shipping an update to every laptop (OTA)

Once a laptop runs a Coco built with the signing key, every new version reaches it by itself:
Coco looks at coco.gradii.ai at launch and every 6 hours, Mochi says **"Coco 0.6.2 is out"**, and one
click on **Update now** downloads it, checks Gradii's signature and SHA-256, installs it and starts
Coco again. Employees can also use **Settings → General → Updates → Check now**, or the tray's
**Update Coco to…**.

**Once, on the Mac:** make the signing key, then commit the public half:

```sh
node windows/scripts/coco-update.mjs init      # private key → Mac Keychain, public → src-tauri/coco-update-key.pub
git add windows/src-tauri/coco-update-key.pub && git commit -m "Coco update signing key"
```

**Each release:**

1. Mac: `node windows/scripts/coco-update.mjs version 0.6.2` (sets it in tauri.conf.json,
   package.json, Cargo.toml and Cargo.lock), make your changes, commit.
2. Windows PC: copy the repo, run `scripts\build-coco.ps1` (section 1).
3. Copy `windows\release\Coco-Windows-0.6.2-setup.exe` (and the `.msi`) back to the Mac's
   `windows/release/`.
4. Mac: `node windows/scripts/coco-update.mjs publish --notes "One line about what's new"`. It signs
   the manifest with the Keychain key, uploads to `coco.gradii.ai/updates/` over SSH and checks
   it back over HTTPS. `node windows/scripts/coco-update.mjs status` shows what is on offer.
5. Optional: to make an old version show "update required", raise **Minimum Coco version** in
   coco.gradii.ai → Settings.

Good to know:
- Laptops still on a Coco built **without** the key (0.6.1 and earlier) can't update themselves:
  install the first keyed version on each by hand once. After that, it's automatic.
- Keep a safe copy of the Keychain item `coco-update-signing` (for example in a password manager). If it's lost,
  `init --force` makes a new one, and every laptop then needs one installer by hand again.
- A hacked web server can't push a fake Coco: without the key, the laptops refuse the manifest.
- Nothing is installed without a click. Per-user installs (setup.exe) update with no admin prompt;
  the per-machine .msi asks for admin rights, as installing it by hand does.

## What differs from the Mac

- **No location**: the dashboard records punches from Windows as "Location off" (not Office/Remote).
- **Work tracking has no websites**: active time, time per app and meeting time (Zoom, Teams,
  Webex in front) only. The Mac reads the browser's domain; on Windows that would mean reading
  window contents, which Coco doesn't do.
- No "Hey Coco, punch in" voice command yet, and no reminder notification when the screen locks.

## Troubleshooting

- The log: `%LOCALAPPDATA%\Coucou\coucou.log` (lines start with `[HR]`, `[Punch]`, `[Policy]`,
  `[Activity]`, `[Company]`). Passwords and codes are never written there.
- "This setup code wasn't accepted": the code was replaced or the employee removed on the
  dashboard. Make a new one there.
- "Gradii HR wants you to punch in first": hr.gradii.ai's punch-in page came first and had no
  Skip button. Punch in from the island, then open Leaves again.
- Defender flags the installer: update its definitions (`Update-MpSignature` in PowerShell), then
  run it again. The installer isn't signed yet.

## For developers

The Gradii code is in `src-tauri/src/gradii/` (Rust: `hr.rs` the hr.gradii.ai client,
`company.rs` coco.gradii.ai, `activity.rs` work tracking, `mod.rs` state and commands) and
`src/core/gradii.ts`, `src/views/gradii.ts`, `src/island/gradii.ts`, `src/settings/gradii.ts`.
Self-update is switched off by `SELF_UPDATE_DISABLED` in `src-tauri/src/update.rs`: never turn
it back on, it would replace Coco with the official Coucou.
