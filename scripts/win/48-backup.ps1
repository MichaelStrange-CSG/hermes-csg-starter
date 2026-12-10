# 48-backup: on macOS this step schedules a nightly local backup of Hermes (a macOS shell script run by a
# Hermes scheduled job, plus Hermes' background service). The backup script is macOS-only, so on Windows
# this step only records that it was skipped.
. (Join-Path $PSScriptRoot 'lib.ps1')
Start-Stage '48-backup'
Info 'Skipped on Windows: the nightly backup (macOS only). Hermes keeps everything in %LOCALAPPDATA%\hermes; include that folder in your own backups.'
Set-Flag 'BACKUP_JOB' 'skipped (Windows)'
Complete-Stage
