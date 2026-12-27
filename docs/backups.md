# Site backups

**English** | [Русский](backups.ru.md) | [← README](../README.md)

The scripts run on the Windows machine that stores the site data. They start
the backup command of each project and copy new archives to a network share.

```mermaid
flowchart LR
    task["Sign-in to Windows"] --> run["Backup of each project"]
    run --> copy["Copy new archives<br/>to the share"]
    copy --> squash["Merge local archives<br/>into one"]
```

**You need:** a network share, Python, and a command in each project that
creates an incremental `*.zip` archive. SiteHub does not create archives
itself.

## 1. Configure the projects

In the `sitehub` directory on Windows, copy `.env.example` to `.env`. For
backups, only these lines are necessary:

```ini
SITEHUB_BACKUP_DEST=\\192.168.0.10\backup
SITEHUB_BACKUP_PYTHON=C:\Python\python.exe
SITEHUB_BACKUP_example=C:\projects\example | data\backups | state.json | docker compose exec example app backup
```

Add one `SITEHUB_BACKUP_<name>` line for each project and delete the sample
lines. `<name>` is the folder on the share. The fields are separated by `|`:

| Field | Value |
| --- | --- |
| 1 | project directory |
| 2 | archive folder in the project |
| 3 | backup state file in the archive folder |
| 4 | backup command. Paths with spaces are not supported |
| 5 | optional `--since`: on the first run, add the date of the newest archive to the command |

> **Warning:** do not keep the full backup in the archive folder. The merge
> includes every `*.zip` file from this folder and then deletes the source
> files.

## 2. Test the backup

Run `backup_all.cmd`. The result is in `backup_all.log`. You can disconnect the
share after this line:

```text
All new archives are on the share: it is safe to disconnect it now.
```

The line appears only if there were new archives and all of them were copied.

## 3. Enable automatic start

```powershell
powershell -ExecutionPolicy Bypass -File .\install_backup_task.ps1
```

The script asks for administrator rights and creates the `SiteHub backups`
task. The task runs when you sign in or unlock Windows, also through RDP.

## 4. Merge archives on the share

The scripts merge only local archives. To merge archives on the share too,
create a weekly task on the machine that stores them. Set your own paths and
project names:

```powershell
$script = 'C:\sitehub\squash_backups.py'
$run = 'example','sample' | ForEach-Object {
    "& 'C:\Python\python.exe' '$script' '\\192.168.0.10\backup\$_' --delete"
}
$action = New-ScheduledTaskAction -Execute 'powershell.exe' `
    -Argument "-NoProfile -ExecutionPolicy Bypass -Command `"$($run -join '; ')`""
$trigger = New-ScheduledTaskTrigger -Weekly -DaysOfWeek Sunday -At 3am
Register-ScheduledTask 'SiteHub squash' -Action $action -Trigger $trigger -Force
```

## Restore

Apply the archives in this order:

1. the full backup
2. all `merged-*.zip` files, from old to new
3. the archives created after the last `merged-*.zip`

## How the scripts behave

- **The share is not available:** no backups are created. The log contains a
  warning, and the exit code is 0.
- **Docker does not answer:** the script waits for about two minutes, then
  continues. Projects that need Docker fail.
- **A copy fails:** the archives of this project are not merged or deleted.
- **Merge:** the result keeps the newest version of each file and the list of
  deleted files. Source files are deleted only with `--delete` and after a check
  of the result.
- **Size limit:** when `merged-*.zip` reaches 2 GiB, the next merge starts a new
  file. To change the limit, use `--max-size-mb`.
- **Local `merged-*.zip` files** are not copied to the share, because the share
  already has this data.
