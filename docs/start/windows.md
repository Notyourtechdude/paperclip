---
title: Windows 11
summary: Clone, install and run Paperclip natively on Windows 11
---

Paperclip runs natively on Windows 11 (x64). You do not need WSL or Docker: the API server, the UI and the embedded PostgreSQL database all run as normal Windows processes.

## One-command setup

Open **PowerShell** as your normal user. Do not use "Run as administrator", because PostgreSQL refuses to start under an elevated account.

```powershell
Set-ExecutionPolicy -Scope Process Bypass -Force
git clone https://github.com/Notyourtechdude/paperclip.git C:\src\paperclip
cd C:\src\paperclip
.\scripts\setup-windows.ps1 -Start
```

If Git is not installed yet, download the script first and let it clone for you:

```powershell
Set-ExecutionPolicy -Scope Process Bypass -Force
iwr https://raw.githubusercontent.com/Notyourtechdude/paperclip/master/scripts/setup-windows.ps1 -OutFile setup-windows.ps1
.\setup-windows.ps1 -Directory C:\src\paperclip -Start
```

When it finishes, open [http://localhost:3100](http://localhost:3100).

### What the script does

1. Stops if the shell is elevated (Administrator).
2. Installs any missing prerequisites with `winget`: Git for Windows, Node.js LTS (24.11 or newer) and the Visual C++ 2015-2022 x64 runtime that the embedded PostgreSQL needs. Pass `-SkipToolInstall` to only check them.
3. Sets `core.longpaths=true` globally, and `core.autocrlf=false` and `core.eol=lf` for the checkout, so scripts, patches and snapshots keep LF endings.
4. Clones the repository when it is not run from inside a checkout.
5. Activates the pnpm version pinned in `package.json` through Corepack (falls back to `npm install -g pnpm`).
6. Runs `pnpm install --frozen-lockfile`, and `pnpm dev` when you pass `-Start`.

| Parameter | Default | Purpose |
| --- | --- | --- |
| `-Directory` | `$HOME\src\paperclip` | Where to clone |
| `-RepoUrl` | this fork | Repository to clone |
| `-Branch` | default branch | Branch to check out |
| `-SkipToolInstall` | off | Check prerequisites only |
| `-Start` | off | Run `pnpm dev` at the end |

## Manual setup

```powershell
winget install --id Git.Git -e
winget install --id OpenJS.NodeJS.LTS -e
winget install --id Microsoft.VCRedist.2015+.x64 -e
# open a new PowerShell window so PATH is refreshed
git config --global core.longpaths true
git clone -c core.autocrlf=false -c core.eol=lf https://github.com/Notyourtechdude/paperclip.git C:\src\paperclip
cd C:\src\paperclip
corepack enable pnpm
pnpm install
pnpm dev
```

Check that it is up:

```powershell
Invoke-RestMethod http://localhost:3100/api/health
```

## Everyday commands

| Task | Command |
| --- | --- |
| Start dev server (API + UI) | `pnpm dev` |
| First-run onboarding, doctor, start | `pnpm paperclipai run` |
| List or stop running dev services | `pnpm dev:list` / `pnpm dev:stop` |
| Update to the latest code | `git pull` then `pnpm install` |

Data (config, embedded database, logs) lives under `%USERPROFILE%\.paperclip`.

## Troubleshooting

**`ENAMETOOLONG` or "Filename too long" during clone or install.** Clone to a short path such as `C:\src\paperclip`, and turn on Windows long path support once from an Administrator PowerShell, then reboot:

```powershell
New-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' -Name LongPathsEnabled -Value 1 -PropertyType DWORD -Force
```

**Embedded PostgreSQL fails to start.** Make sure you are not in an elevated shell, that the Visual C++ runtime is installed, and that nothing else is using the database port. To use your own PostgreSQL instead, set `DATABASE_URL` before `pnpm dev`:

```powershell
$env:DATABASE_URL = "postgres://paperclip:paperclip@localhost:5432/paperclip"
```

**`EPERM: operation not permitted, symlink`.** The install scripts use directory junctions on Windows, which need no special rights. If another tool still needs real symlinks, turn on **Settings > System > For developers > Developer Mode**.

**Scripts are blocked by execution policy.** Run `Set-ExecutionPolicy -Scope Process Bypass -Force` in the same window first. It only applies to that window.

**`pnpm` not found after setup.** Open a new PowerShell window so the updated PATH loads.

**Antivirus makes installs very slow.** Add the checkout folder and `%USERPROFILE%\.paperclip` to Microsoft Defender exclusions. Avoid cloning into OneDrive.

**Shell-script commands** (`pnpm db:backup`, `pnpm release`, the `smoke:*` scripts) are bash scripts. Run them from Git Bash, or use WSL2 for release and smoke tooling.
