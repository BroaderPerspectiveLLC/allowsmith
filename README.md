<p align="center">
  <img src="media/allowsmith-icon.png" alt="Allowsmith icon" width="96" height="96">
</p>

# Allowsmith (Muse Auto Approver)

**macOS only.** Auto-clicks Meta Muse HITL prompts (**Allow for this task**, **Allow once**, **Allow**) so long-running tasks don’t sit waiting on you.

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

Then enable **Hammerspoon** under **System Settings → Privacy & Security → Accessibility**, and confirm the menu bar shows **Allowsmith: ON**.

For 24/7: Hammerspoon → Preferences → **Launch Hammerspoon at login**.

---

## Menu toggles (click **Allowsmith: ON**)

| Toggle | What it does |
|--------|----------------|
| **Allowsmith Enabled** | Master on/off (also `⌘ ⌥ ⇧ M`) |
| **Notify on click** | Brief on-screen alert when a button is pressed |
| **Computer use** | Auto-accept computer-control / computer-use prompts |
| **Other approvals** | Auto-accept everything else (connectors, web, files, …) |
| **Allow for this task** / **Allow once** / **Allow** | Fine-grained button-label filter |
| **Debug: Dump Muse Buttons…** | List Muse AX labels if Meta renames UI |
| **Open prefs file…** | Edit saved toggles (`allowsmith.json`) |

Defaults: both approval kinds on, all button labels on. Turn **Other approvals** off if you only want computer-use clicks (or the reverse). Prefs persist across reloads.

Classification uses nearby prompt text (phrases like “computer use”, “computer control”, “control your Mac”). If Meta changes wording, tweak `computerUseKeywords` in `allowsmith.lua` or use **Debug**.

---

## Safety

- Only targets Meta Muse (bundle `com.meta.endo`)
- Generic **Allow** still uses a local dialog word-filter (`Delete`, `Purchase`, …)
- Muse-specific labels (**Allow for this task**, **Allow once**) are trusted and not blocked by chat history
- Pause anytime from the menu or hotkey

---

## How it works

Hammerspoon polls Muse’s Accessibility tree ~3×/sec and calls `AXPress` (no cursor warp).

---

## Troubleshooting

**Skipped / not clicking**  
Menu → **Debug: Dump Muse Buttons…** while the dialog is open. Confirm the label matches exactly.

**Menu bar missing Allowsmith: ON**  
Reload Hammerspoon config; confirm `require("allowsmith")` is in `~/.hammerspoon/init.lua`.

**Accessibility**  
Re-add Hammerspoon after updates under Privacy & Security → Accessibility.

**Upgrading from Muse Auto-Approver**  
Re-run `./install.sh`. It migrates `init.lua`, installs `allowsmith.lua`, and removes the old `muse_watcher.lua`. Existing prefs in `muse_auto_approver.json` are still read until you change a toggle (then saved as `allowsmith.json`).

---

## Disclaimer

You are responsible for what you auto-approve. Pause when you want manual control.

## License

MIT — see [LICENSE](LICENSE).
