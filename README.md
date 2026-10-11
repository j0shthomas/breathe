# breathe

A macOS menu bar app that shows a breathing reminder overlay at configurable intervals.

Built with a single Swift file — no Xcode required.

## Install

```bash
git clone https://github.com/joshuajthomas/breathe.git
cd breathe
./start.sh
```

`start.sh` compiles the app on first run and starts it in the background. The app appears as 🌬 in your menu bar.

## Usage

- Click the menu bar icon to test a reminder or open Preferences
- In Preferences, add/edit/remove reminders with custom intervals, colours, and breath timing
- Settings persist across restarts via `UserDefaults`
- **Click the circle to dismiss a reminder.** Clicks that miss the circle pass through to
  the app underneath, so the overlay never blocks anything

## Beating habituation

A reminder that looks identical and arrives on a predictable schedule stops registering
after a few dozen firings — the brain habituates to the pattern. Two defences:

**Nothing repeats.** Every firing varies its interval (±40% of the configured value, so
5 min lands anywhere in 3–7 min), its corner, its diameter, and its hue (±25°). There's
no stable pattern left to learn.

**Ignoring one isn't free.** The overlay no longer hides itself. Once you've had the
configured number of breaths without acknowledging it, it escalates:

| Stage | Trigger | Behaviour |
|---|---|---|
| 0 | fires | small circle, random corner, on every screen |
| 1 | after `cycles` breaths | drops to the screen holding your cursor, grows 1.6×, drifts toward the centre |
| 2 | 10s later | centred and large, rest of the screen dims |

It holds at stage 2 until you click it, then gives up after 2 minutes on the assumption
you've left your desk. A new reminder won't reset a standing one — otherwise ignoring it
would quietly become free again.

Tunables are the `k*` constants at the top of `breathe.swift`.

---

*Created with [Claude](https://claude.ai)*
