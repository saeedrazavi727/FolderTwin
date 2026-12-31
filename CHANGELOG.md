# FolderTwin — changes

## v1.1 — 2026-12-31

Cleanup-tab wording only; the cleanup logic (`Job.ps1`) is unchanged.

- The dated-folder section now says plainly that it deletes **folders**: a dated folder is removed together with everything inside it (all files and subfolders).
- The files section now says plainly that it deletes **files only**, inside the named subfolder (e.g. `Archive`); the folders themselves are kept.
- The same clarification is in the tooltips and in `README.md` / `README.fa.md`.
- The About box shows `FolderTwin v1.1`.

Files changed since the previous version: `strings.ps1` (Persian / English / German texts), `README.md`, `README.fa.md`, `CHANGELOG.md` (new).