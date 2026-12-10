# 02-admin: on macOS this step installs Apple's Command Line Tools and Homebrew, the only parts of the
# install that may need admin rights. Windows needs neither (the Hermes installer brings its own git), and
# nothing in the Windows install needs admin rights, so this step only records that it was skipped.
. (Join-Path $PSScriptRoot 'lib.ps1')
Start-Stage '02-admin'
Info 'Not needed on Windows: no admin rights, Command Line Tools or Homebrew are used here (macOS-only step).'
Set-Flag 'BREW_SKIP' 'Windows (no Homebrew)'
Complete-Stage
