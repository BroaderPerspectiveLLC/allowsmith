<p align="center">
  <img src="media/allowsmith-icon.png" alt="Allowsmith icon" width="96" height="96">
</p>

# Allowsmith (Muse Auto Approver)

**macOS only.** Auto-clicks Meta Muse HITL prompts (**Allow all once**, **Allow for this task**, **Allow once**, **Allow**) so long-running tasks don’t sit waiting on you.

Uses [Hammerspoon](https://www.hammerspoon.org/) + macOS Accessibility. Not affiliated with Meta.

> **Windows:** coming soon (beta). Not shipping yet — needs a Windows machine to validate UI Automation against Muse before release.

---

## Demo

Muse asks **Allow for this task**. Allowsmith clicks it, and the task continues.

![Allowsmith clicks Allow for this task](media/Allowsmith-demo.gif)

[Watch the full demo](https://broaderperspectivellc.github.io/allowsmith/) — no install needed. The recording is also in [`media/Allowsmith-Demo.mp4`](media/Allowsmith-Demo.mp4).

---

## Quick install

**From a clone**

```bash
git clone https://github.com/BroaderPerspectiveLLC/allowsmith.git
cd allowsmith
./install.sh
```

**Double-click:** open `Install.command` in Finder.

**One-liner:**

```bash
ALLOWSMITH_REPO=BroaderPerspectiveLLC/allowsmith \
  curl -fsSL https://raw.githubusercontent.com/BroaderPerspectiveLLC/allowsmith/main/install.sh | bash
```

The installer will:

1. Download the official Hammerspoon app if it is missing (Homebrew only if that download fails)  
2. Copy the watcher into `~/.hammerspoon/`  
3. Wire `init.lua`  
4. Open the Accessibility settings pane  

Then enable **Hammerspoon** under **System Settings → Privacy & Security → Accessibility**, and confirm the menu bar shows **Allowsmith: ON**. That means approvals are on and Guardrails are on.

For 24/7: Hammerspoon → Preferences → **Launch Hammerspoon at login**.

---

## Menu toggles (click **Allowsmith: ON**)

| Toggle | What it does |
|--------|----------------|
| **Allowsmith Enabled** | Master on/off (also `⌘ ⌥ ⇧ M`) |
| **Notify on click** | Brief on-screen alert when a button is pressed |
| **Guardrails** | Pause on risky prompts and approval loops. Turn off for fully autonomous approvals |
| **Browser Muse** | Also approve prompts in `muse.ai` browser windows, including separate profiles |
| **Reply prompts** | Click **Reply** only when **Don't reply** is beside it. Leave off to keep message replies manual |
| **Computer use** | Auto-accept computer-control / computer-use prompts |
| **Other approvals** | Auto-accept everything else (connectors, web, files, …) |
| **Allow all once** / **Allow for this task** / **Allow once** / **Allow** | Fine-grained button-label filter |
| **Debug: Dump Muse Buttons…** | List Muse AX labels if Meta renames UI |
| **Open prefs file…** | Edit saved toggles (`allowsmith.json`) |

Defaults: Guardrails on, Browser Muse off, Reply prompts off, both approval kinds on, all button labels on. Turn **Browser Muse** on to watch every visible `muse.ai` window in Edge, Chrome, Safari, and other supported browsers. Turn **Reply prompts** on to auto-click **Reply** when Muse asks whether to reply to a person. Turn **Guardrails** off if you want Muse to run fully autonomous. Turn **Other approvals** off if you only want computer-use clicks (or the reverse). Prefs persist across reloads.

Menu bar states: **ON** means approvals with Guardrails, **AUTO** means fully autonomous approvals, **OFF** means paused.

Classification uses nearby prompt text (phrases like “computer use”, “computer control”, “control your Mac”). If Meta changes wording, tweak `computerUseKeywords` in `allowsmith.lua` or use **Debug**.

---

## Safety

- Targets the Meta Muse app (bundle `com.meta.endo`)
- **Browser Muse** is off by default. When on, Allowsmith watches `muse.ai` windows and clicks **Allow** only when a nearby **Deny** button and Muse prompt text are present
- **Reply prompts** is off by default. When on, Allowsmith clicks **Reply** only when **Don't reply** is in the same prompt. Other **Reply** buttons in the chat are left alone
- Keep each Muse browser session in its own visible window. A background tab may stay hidden until that tab is selected
- **Guardrails** are on by default and apply to **Allow all once**, **Allow for this task**, **Allow once**, and **Allow**
- Guardrails scan the local prompt text for risky words and phrases such as `Delete`, `Purchase`, `Send`, `Password`, `Terminal`, and `sudo`
- Reply prompts still use Guardrails, except the **Send** keyword. Reply and email prompts often say send, and that wording should not pause **Reply**
- Guardrails also pause Allowsmith after 8 approvals in 10 seconds, or if the same prompt is approved 3 times within 30 seconds
- A Guardrails pause turns Allowsmith **OFF** and shows the reason. Dismiss the Muse prompt, then turn Allowsmith back on
- Turn **Guardrails** off in the menu for fully autonomous approvals
- Pause anytime from the menu or hotkey

---

## How it works

Hammerspoon polls Muse’s Accessibility tree ~3×/sec and calls `AXPress` (no cursor warp). With **Browser Muse** on, it also scans every open `muse.ai` browser window.

---

## Troubleshooting

**Skipped / not clicking**  
Menu → **Debug: Dump Muse Buttons…** while the dialog is open. Confirm the label matches exactly. Stacked prompts use **Allow all once** at the bottom. If the menu bar shows **Allowsmith: OFF** after a Guardrails pause, dismiss that Muse prompt and turn Allowsmith back on. For browser prompts, turn **Browser Muse** on and keep the `muse.ai` window visible. For reply prompts, turn **Reply prompts** on.

**Menu bar missing Allowsmith: ON**  
Reload Hammerspoon config; confirm `require("allowsmith")` is in `~/.hammerspoon/init.lua`. **Allowsmith: AUTO** is expected when Guardrails are off.

**Accessibility**  
Re-add Hammerspoon after updates under Privacy & Security → Accessibility.

---

## Disclaimer

You are responsible for what you auto-approve. Pause when you want manual control.

## License

MIT — see [LICENSE](LICENSE).
