# FolderTwin

> فارسی: [README.fa.md](README.fa.md) · Deutsch: see *Languages* below

**FolderTwin** is a Windows desktop tool (PowerShell 5.1 + WinForms) that copies a source folder to a destination folder and then cleans up old dated folders — on a schedule, with a normal graphical window.

It is a small, self-contained "backup copy + cleanup" utility:

- copy a folder tree to another drive (relative structure, flat, or contents-only)
- delete dated folders older than N days in the destination and/or source (with an excluded subfolder and excluded file names)
- optional speed limit for the copy, live progress and speed in the status bar
- optional Telegram / webhook report when a run finishes
- Windows Task Scheduler registration (create / update / enable / disable / delete) directly from the window
- UI languages: **فارسی (Persian, RTL)**, **English**, **Deutsch (German)**

Deliberately **no robocopy** — the copy engine is pure PowerShell/.NET. Nothing to install; no external modules.

---

## Why FolderTwin?

FolderTwin came out of a real, everyday need in a small IT department: back up a large folder of database files (SQL Server `.bak` files, exports and dumps) to a second storage every night, and keep only the last few days so the disk never fills up.

In setups like this the production data often sits on one **iSCSI LUN** and the backup target on another one (or on a disk attached to another host) — two separate volumes, with the destination somewhere else on the network. And that destination is not necessarily on a wired LAN: quite often the iSCSI target is on a separate backup server and the host reaches it over a **wireless link** or an **internet / remote-office connection** that has **no stable speed** — bandwidth constantly rises and falls, latency is high, and the link occasionally drops. Copying by hand in Explorer works once, but as an unattended nightly job it is not dependable, especially over such a link:

- Explorer copy has no checkpoint: if it stops half-way (logoff, RDP disconnect, a locked file, the wireless link dropping), you find out the next morning, and nothing tells you which file it was;
- over an unstable link a plain copy of a multi-gigabyte file stalls quickly: speed falls to zero, requests time out, and some tools start the same file again from the beginning;
- there is no "skip unchanged files" — every night it copies everything again, which on a multi-gigabyte backup set takes hours and saturates the link;
- there is no speed limit, so a copy that starts at 02:00 on a slow link may still be running at 08:00 — the line is still busy when people arrive for work;
- dated folders pile up, and someone has to remember to delete the old ones.

**Robocopy** is the obvious next step, and it is what we tried first. In the author's environment it was not a good fit for these hosts: it is a large tool with many switches and its own exit-code rules, endpoint protection tends to take an interest in it, runs can hang on a slow or full volume, and it only does the copy half of the job — retention, scheduling, logging and alerting still have to be built around it. The same was true of the other copy tools we tried: plain copy/paste and the usual synchronisers behaved unpredictably when the two volumes are iSCSI LUNs and the destination is somewhere else.

FolderTwin was written as "one small thing that does the whole job and is easy to audit":

- a **single set of PowerShell 5.1 scripts** — PowerShell is on every Windows machine, so there is no agent, no service, no external module and no installer;
- its **own copy engine** — chunked, with a configurable rate limit, skip-unchanged, timestamp preservation, and a clean cancel that removes the partial file; it behaves more gently on a slow or unstable link;
- **cleanup built in** — dated folders (`yyyyMMdd`, …) older than N days on both sides, plus an excluded `Archive` subfolder whose files are aged by last-write time;
- **Task Scheduler integration** and an **optional Telegram / webhook report**, so an administrator learns the result of last night's run without logging in;
- a **GUI in Persian, English and German** for the people who actually run it.

FolderTwin was written with these links in mind: the copy engine works in chunks and a **speed limit** lets you keep the rate below the bandwidth of the wireless link so the line is never saturated; **skip unchanged files** means that if a run is cut short, the files that already completed are not copied again next time and only the rest moves on; and the **start / end window** lets the copy run only during quiet hours, even if it takes several nights.

FolderTwin is not a replacement for a full backup product such as Veeam or SQL Server's own backup jobs. It moves and grooms the files those products write. If your backup is "a folder that is copied to another volume every night and old copies are removed", FolderTwin is aimed at you.

Typical uses: SQL Server backup folders, database dump and export folders, VM exports, large log archives, and any other folder where dated subfolders keep accumulating.

---

## Quick start

1. Put the folder anywhere permanent, e.g. `D:\Tools\FolderTwin`.
2. Double-click **`FolderTwin.cmd`**. The window opens (a console window may flash for an instant while it starts; `-WindowStyle Hidden` hides it right after).
3. On the first run, defaults are used:

   | Setting | Default |
   |---|---|
   | Source | `D:\BackupSource` |
   | Destination | `E:\BackupCopy` |
   | Cleanup (destination) | root empty = same as Destination, keep 4 days, excluded subfolder `Archive` |
   | Cleanup (source) | root empty = same as Source, keep 19 days, excluded subfolder `Archive` |
   | Scheduled task name | `FolderTwin` |

   Change them in the **Copy** and **Cleanup** tabs, then press **Save settings**.
4. In the **Schedule** tab set the time and repetition and press **Create / update task**. Windows asks for elevation (UAC) — accept it.
5. Optional: run `install-shortcut.vbs` to create Desktop and Start Menu shortcuts (with the app icon). The shortcut starts `powershell.exe` directly — the same way the GUI is started when you double-click it from Explorer — so it is the most antivirus-friendly way to open the app.

Requirements: Windows 10/11, Windows PowerShell 5.1 (built into Windows). No admin rights needed except for Task Scheduler operations, where the app raises the UAC prompt itself.

> If the window does not open, the app writes `data\ui-diag.log` next to itself; the last line shows how far it got or what failed.

### Execution policy

The launchers do **not** use `-ExecutionPolicy Bypass`; they rely on the standard Windows default (**RemoteSigned**, which allows local unsigned scripts). If you downloaded the files from the internet, Windows may attach a "downloaded from the internet" mark — clear it once:

```powershell
Get-ChildItem -Path "D:\Tools\FolderTwin" -Recurse | Unblock-File
```

If your machine has an unusually strict policy, either run once:

```powershell
Set-ExecutionPolicy -Scope CurrentUser RemoteSigned
```

or start the GUI manually: `powershell -NoProfile -STA -File .\ui.ps1`.

---

## Files

| File | Purpose |
|---|---|
| `ui.ps1` | Main window (entry point of the GUI) |
| `ui-form.ps1` | Builds the window and controls |
| `ui-bind.ps1` | Loads/saves the form ↔ `settings.json` |
| `ui-helpers.ps1` | UI helpers (colors, fonts, labels, buttons…) |
| `strings.ps1` | UI texts in Persian, English and German |
| `job.ps1` | Core: copy engine, cleanup, full run, logging, reports, CLI |
| `scheduler.ps1` | Create/edit/enable/disable/delete the Task Scheduler task |
| `FolderTwin.cmd` | Launcher: runs `ui.ps1` in a hidden PowerShell window |
| `cli-preview.cmd` | CLI: preview only (nothing is changed) |
| `cli-run.cmd` | CLI: run the full job now |
| `install-shortcut.vbs` | Creates Desktop / Start Menu shortcuts (target `powershell.exe … ui.ps1`) |
| `app.ico` | Application icon |
| `settings.json` (runtime) | Settings, created after the first save |
| `state.json` (runtime) | Last run (success, time, preview?) |
| `logs\job-YYYY-MM-DD.log` (runtime) | Daily log |
| `data\` (runtime) | Lock, schedule request/response, settings backups, diagnostics |

Do not rename the files. If you move the whole folder, press **Create / update task** once so the scheduled task points to the new path.

---

## The window

**Top bar:** Save settings · Run full · Preview · Stop · Exit · Open app folder · Language (فارسی → English → Deutsch).

**Copy tab**

- Source and destination: a text box plus a *drive* combo box (drive letter, label, free space). Picking a drive only changes the drive prefix and keeps the rest of the path (`D:\BackupSource\data` → `E:\BackupCopy\data`); an empty path becomes the drive root. The "Browse…" button re-syncs the combo with the path.
- Mode: *Relative* (keep folder structure), *Flat* (all files in the destination root), *Contents* (contents of the source root go to destination).
- Options: skip unchanged files, skip files newer in destination, preserve timestamps, delete extra files in destination, exclude name patterns (one per line or comma-separated), include only these extensions.
- **Speed limit:** "Limit copy speed" + "Max speed (MB/s)". When enabled, files are copied in chunks at the chosen rate (0 = unlimited). Status bar shows `Copy: 12 files | 45.3 MB/s | 1.2 GB`. If stopped mid-copy, the partial destination file is removed.

**Cleanup tab** (two sections: destination and source)

- Enabled, root path, keep-days.
- **Folders:** dated folders (`yyyyMMdd`, or the chosen format) older than N days are deleted together with everything inside them (all files and subfolders); excluded folder names (e.g. `Archive`) are kept.
- **Files:** files inside a subfolder (e.g. `Archive`) are removed by last-write time; the folder itself stays and excluded file names are kept.
- Dated folder format: `yyyyMMdd`, `yyyy-MM-dd`, `yyyy_MM_dd`.
- "Keep N days" means anything dated before *today minus N days* is removed.

**Schedule tab**

- Task enabled, start time (HH:mm), optional end time (HH:mm), repetition: Daily / Weekdays (Mon–Fri) / Weekly (pick a day) / Once (`2026-12-30 02:00`) / Multiple times per day (`02:00, 14:30`).
- **Backup window (start → end):**
  - a scheduled run that starts outside `[start, end]` is skipped and logged;
  - if the end time is reached during a run, the job stops at that moment (the rest is copied next time);
  - an empty end time = no limit; end < start = window continues past midnight (`22:00` → `06:00`);
  - for Once/Multiple only the end time applies; manual Run/Preview ignore the window.
- "Run as soon as possible after a missed start", "Run only when the user is logged on".
- Task name (default `FolderTwin`).
- Buttons: Create / update, Enable, Disable, Delete, Refresh.
- Status: installed?, state, last run, next run, last result, triggers.

**Logs tab:** daily log files, log viewer, buttons to open the logs folder and `settings.json`.

**More settings tab:** settings backup before each run + keep-days, log keep-days, Telegram notification (bot token, chat id, event: errors only / always / success only, test button), webhook URL + test button, report content checkboxes (copy summary, cleanup summary, error message, details), About.

**Bottom:** last run, live output/report, status bar.

---

## Run, preview, stop

- **Preview** checks everything and prints a summary but changes nothing.
- **Run full** (after confirmation): copy → cleanup destination → cleanup source.
- **Stop** becomes available during a run; the job stops after the current file.
- Only one job at a time (`data\run.lock`) and only one window of the app (single-instance mutex).

---

## Command line

```
powershell -NoProfile -File job.ps1 --run
powershell -NoProfile -File job.ps1 --preview
powershell -NoProfile -File job.ps1 --copy
powershell -NoProfile -File job.ps1 --cleanup-e      # cleanup destination
powershell -NoProfile -File job.ps1 --cleanup-d      # cleanup source
```

Other options: `--force`, `--quiet`, `--no-notify`, `--scheduled` (scheduled mode: applies the start/end window), `--result-file out.json`, `--help`.

`cli-preview.cmd` and `cli-run.cmd` wrap `--preview` / `--run` and pause at the end.

---

## Scheduling (Task Scheduler)

The task (default name `FolderTwin`) runs:

```
powershell.exe -NoProfile -NonInteractive -WindowStyle Minimized -File "<app folder>\job.ps1" --run --scheduled --quiet
```

- Registering the task does **not** run it immediately: the trigger starts at the next future occurrence. For "Once", a past date/time is rejected.
- "Start when available": if enabled and the PC was off at the scheduled time, Task Scheduler catches up and the job checks that it is still inside `[start, end]`.
- Creating/changing a task needs administrator rights; the app opens the UAC prompt itself. Cancelling UAC shows a "admin operation cancelled" message.
- After changing times or paths, press **Create / update task** again.
- "Last result": `0` = success, `267009` = running.

---

## Settings, logs, backups

- `settings.json` sits next to the scripts (JSON with BOM for Persian text). A broken JSON falls back to defaults with a warning.
- `state.json`: `LastRun` (time, success, preview).
- Log file: `logs\job-YYYY-MM-DD.log`; logs older than the keep-days setting are removed.
- Settings backup: `data\settings-backups\settings-YYYYMMDD-HHmmss.json`, old ones pruned.

---

## Telegram and webhook (optional)

**Telegram:** put the BotFather token and chat id in *More settings*, enable the notification and choose the event. "Send test message" verifies it. Both manual runs and scheduled runs send the notification. `--no-notify` disables it for a run.

**Webhook:** set the URL and enable it. "Send test webhook" sends a test JSON. It is sent under the same condition as Telegram (notifications enabled + event matches the result). If both are enabled, both are sent.

Report content checkboxes decide what is included (for both channels): copy summary (files copied/skipped, size, average speed), cleanup summary, error text, details (up to 50 log lines).

Request body (`Content-Type: application/json; charset=utf-8`):

```json
{
  "app": "FolderTwin",
  "event": "run-report",
  "status": "OK",
  "success": true,
  "time": "2026-12-30 02:15:41",
  "duration": "12 sec",
  "error": "",
  "message": "FolderTwin: OK\nTime: ...\nCopy: ...",
  "copy": { "filesCopied": 120, "filesSkipped": 30, "foldersCreated": 4, "deletedFiles": 2,
            "deletedFolders": 1, "bytesCopied": 98765432, "size": "94.2 MB", "averageMBps": 45.3 },
  "cleanup": { "destination": { "folders": 3, "files": 5, "freedBytes": 123456, "freed": "120.6 KB" },
               "source": { "folders": 0, "files": 0, "freedBytes": 0, "freed": "0 B" } },
  "details": ["COPIED  a\\b.txt  (12.3 KB)"]
}
```

The `copy`, `cleanup` and `details` blocks appear only when their checkbox is on. A test report uses `event: "test"`. Webhook errors are logged as `Webhook (...)` at WARN level.

---

## Antivirus notes (Kaspersky and others)

A PowerShell script that is started hidden and modifies many files can look suspicious to heuristic scanners. FolderTwin is deliberately written to stay boring:

- no in-memory C# compilation (`Add-Type`), no obfuscation, no `EncodedCommand`, no downloads at runtime — the only outbound network calls are the Telegram / webhook URLs you enter yourself;
- no `-ExecutionPolicy Bypass` anywhere — local scripts run under the default policy;
- the scheduled task and UAC helper use a minimized window, not a hidden one;
- the GUI is started by a plain `.cmd` file (or a shortcut) that runs `powershell.exe -NoProfile -STA -File ui.ps1` **directly** — there is no VBScript launcher any more, so Kaspersky's default Adaptive Anomaly Control rule *"Start of PowerShell from the VBScript script"* does not apply (it blocked the old `start.vbs` → PowerShell start).

If your antivirus still shows a prompt the first time, it usually means the files carry the "downloaded from the internet" mark. Clear it with `Unblock-File` (see *Execution policy* above), or add the FolderTwin folder to the antivirus exclusions:

- **Kaspersky:** on the notification of a blocked action click **Request access**, or add an exclusion: Settings → Security → Threats and Exclusions → *Manage exclusions* → Add the FolderTwin folder. If a rule still blocks starting the GUI from `FolderTwin.cmd`, use the Desktop shortcut made by `install-shortcut.vbs` instead (Explorer → `powershell.exe` directly).
- **Windows Defender:** Windows Security → Virus & threat protection → Exclusions → Add the FolderTwin folder.

All scripts are plain text — open them in Notepad or VS Code and read them; nothing is compiled or hidden.

---

## Project layout

```
FolderTwin/
├─ FolderTwin.cmd
├─ cli-run.cmd
├─ cli-preview.cmd
├─ install-shortcut.vbs
├─ app.ico
├─ ui.ps1           ui-form.ps1   ui-bind.ps1   ui-helpers.ps1
├─ job.ps1          scheduler.ps1  strings.ps1
├─ README.md        README.fa.md   LICENSE
└─ .gitignore
```

## Languages

The UI is available in **فارسی** (right-to-left), **English**, and **Deutsch**. Pick the language from the **Language** dropdown in the top bar; the choice is saved in `settings.json` (`Language`) and the window rebuilds in that language.

## License

MIT — see [LICENSE](LICENSE).
