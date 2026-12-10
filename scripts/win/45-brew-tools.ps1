# 45-brew-tools: on macOS this step installs OCR / document command-line tools (tesseract, ocrmypdf, pandoc,
# exiftool, qpdf, poppler) and LibreOffice with Homebrew. There is no Homebrew on Windows, so this step only
# records that it was skipped. Hermes works without them; the Python document and data libraries from
# step 38 are installed on Windows too.
. (Join-Path $PSScriptRoot 'lib.ps1')
Start-Stage '45-brew-tools'
Info 'Skipped on Windows: the Office/OCR command-line tools and LibreOffice (installed with Homebrew on macOS only). Hermes works without them; it cannot read scanned PDFs or convert Office files on its own.'
Set-Flag 'BREW_TOOLS' 'skipped (Windows)'
Complete-Stage
