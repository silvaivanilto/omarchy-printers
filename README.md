# Omarchy Printers (`omarchy-printers`)

An Omarchy shell bar widget and keyboard-driven panel for CUPS: the print queue, printer settings, hardware maintenance and printer setup.

## Features

- **Bar icon**: printer status, a badge with the number of queued jobs, the urgent color when a printer needs attention or CUPS is stopped, and a tooltip in your language.
  - Left click: open the panel · Right click: refresh · Middle click: open `system-config-printer`.
- **Queue (`1`)**: active jobs and recent history; hold, release, reprint, move to another printer, cancel one job or the whole queue; print a file (PDF, image, text), with recent files from Downloads, Documents and Desktop one click away.
- **Printers (`2`)**: set the default, pause and resume, ink and toner levels, a maintenance drawer per printer (see below), and an options drawer (accepting jobs, shared, paper size, color, quality, duplex, error policy, description, location, remove).
- **Maintenance** (the printer card's *Maintenance* button): nozzle check, head cleaning, test page, ink level report, auto-configure, and a guided two-step head alignment, through whichever backend the driver supports:
  - `application/vnd.cups-command` drivers
  - Epson ESC/P-R drivers via `commandtoescpx` (`application/vnd.cups-raw`)
  - HPLIP (`hp-clean`, `hp-align`, `hp-levels`)
- **Setup (`3`)**: discover network (IPP, IPPS, DNS-SD) and USB printers, add one by URI, toggle CUPS server settings, and start or restart `cups.service`.
- **Notifications**: a print that finishes or fails, and a printer that starts needing attention.
- **Translations**: English and Portuguese (`pt`, also used for `pt-BR`), switching live with the system language.

## Requirements

- `cups` and `python-pycups`
- Optional: `system-config-printer`, `cups-filters` (`commandtoescpx`, for Epson maintenance), `hplip`

## Installation

```bash
omarchy plugin add https://github.com/silvaivanilto/omarchy-printers --enable
```

## Keyboard shortcuts (panel open)

- `1`–`3` or `←` / `→` (`h` / `l`): switch tabs
- `↑` / `↓` (`j` / `k`): move through the list
- `Enter` / `Space`: hold, release or reprint a job; expand a printer; add a discovered printer
- `x` / `Delete`: cancel a job or remove a printer
- With a printer's maintenance drawer open: `n` nozzle check · `c` clean heads · `t` test page
- `p`: pause/resume · `r`: refresh · `a`: scan for printers · `o`: open `system-config-printer`
- `Esc`: close the open drawer, then the panel

## IPC

```bash
omarchy-shell omarchy-printers toggle
omarchy-shell omarchy-printers status
omarchy-shell omarchy-printers maintenance test-page <printer>
omarchy-shell omarchy-printers maintenance nozzle-check <printer>
omarchy-shell omarchy-printers maintenance clean-heads <printer>
omarchy-shell omarchy-printers maintenance report-levels <printer>
omarchy-shell omarchy-printers maintenance auto-configure <printer>
omarchy-shell omarchy-printers printAlignment <printer> 1
omarchy-shell omarchy-printers setAlignment <printer> 1 7
omarchy-shell omarchy-printers togglePause <printer>
omarchy-shell omarchy-printers setDefault <printer>
omarchy-shell omarchy-printers cancelAll [printer]
omarchy-shell omarchy-printers discover
```

An empty `<printer>` means the default printer.

## Layout

| File | Role |
|---|---|
| `Panel.qml` | Bar icon, panel shell, keyboard handling, confirmation dialog, IPC |
| `QueueTab.qml`, `PrintersTab.qml`, `SetupTab.qml` | The three tabs |
| `MaintenanceDrawer.qml` | A printer's maintenance drawer, inside its card |
| `Service.qml` | Polling, CUPS snapshot, actions and notifications |
| `Model.js` | Pure helpers: validation, sanitizing, labels, notification diffing |
| `cups_ctl.py` | CUPS backend; every command prints one JSON object |
| `ActionButton`, `Card`, `EmptyText`, `ListSurface`, `PlainText`, `Stepper`, `SwitchRow`, `TrackedDropdown`, `TrackedField` | Shared building blocks |

## Testing

```bash
python3 -m unittest discover -s tests -v
omarchy plugin validate .
```
