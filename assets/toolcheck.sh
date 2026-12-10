#!/bin/zsh
# Smoke test for the document/data tools (S81): each tool does its real job on a throwaway sample.
# Usage: toolcheck.sh   -> prints one PASS/FAIL line per tool; exit 0 only if all pass. Local only, no network.
set -u
T="$(mktemp -d)"; cd "$T" || exit 1
fail=0; ok(){ print -r -- "PASS  $1"; }; bad(){ print -r -- "FAIL  $1"; fail=1; }
DOC="$(hermes pm environment documents --extra documents --extra documents-pdf 2>/dev/null)"
DATA="$(hermes pm environment data --requirement 'pandas>=3.1.1,<3.2' --requirement 'matplotlib>=3.11.2,<3.12' --requirement 'openpyxl==3.1.5' 2>/dev/null)"

# 1. A scanned-looking page (image only, no text layer) with known text
"$DATA" - <<'EOF'
import matplotlib; matplotlib.use("Agg")
import matplotlib.pyplot as plt
from PIL import Image
fig = plt.figure(figsize=(8.5, 3), dpi=200); fig.text(0.05, 0.5, "Invoice 4821 audit ALPHA7", fontsize=28)
fig.savefig("scan.png"); Image.open("scan.png").convert("RGB").save("scan.pdf", resolution=200)
EOF
[[ -s scan.pdf ]] || bad "sample page"

# 2. tesseract: read the image
o="$(tesseract scan.png - 2>/dev/null)"; [[ "$o" == *4821* && "$o" == *ALPHA7* ]] && ok "tesseract $(tesseract --version 2>&1 | head -1 | awk '{print $2}') read: $o" || bad "tesseract read: $o"

# 3. ocrmypdf: give the image-only PDF a text layer
before="$(pdftotext scan.pdf - 2>/dev/null | tr -d '[:space:]')"
ocrmypdf -q scan.pdf ocr.pdf 2>/dev/null; after="$(pdftotext ocr.pdf - 2>/dev/null | tr -s '[:space:]' ' ')"
[[ -z "$before" && "$after" == *4821* ]] && ok "ocrmypdf $(ocrmypdf --version): text layer added: $after" || bad "ocrmypdf (before='$before' after='$after')"

# 4. qpdf: structure check of the OCR'd PDF
qpdf --check ocr.pdf >/dev/null 2>&1 && ok "qpdf $(qpdf --version | head -1 | awk '{print $3}'): ocr.pdf has no errors" || bad "qpdf --check"

# 5. pandoc: markdown -> Word with real heading and list styles
printf '# Field note\n\n1. First step\n2. Second step\n\n- a bullet\n' > n.md
pandoc n.md -o n.docx 2>/dev/null
s="$("$DOC" -c "import docx;print('|'.join(p.style.name for p in docx.Document('n.docx').paragraphs))" 2>/dev/null)"
[[ "$s" == *"Heading 1"* ]] && ok "pandoc $(pandoc --version | head -1 | awk '{print $2}'): docx styles $s" || bad "pandoc docx styles: $s"

# 6. exiftool: write then read a photo's taken-time on a scratch copy
"$DATA" -c "from PIL import Image; Image.new('RGB',(64,64),'gray').save('p.jpg')"
exiftool -q -overwrite_original '-DateTimeOriginal=2026:11:24 21:30:00' p.jpg >/dev/null 2>&1
d="$(exiftool -s3 -DateTimeOriginal p.jpg 2>/dev/null)"; [[ "$d" == "2026:11:24 21:30:00" ]] && ok "exiftool $(exiftool -ver): DateTimeOriginal $d" || bad "exiftool read: $d"

# 7. pandas + matplotlib: group, count, chart
"$DATA" - <<'EOF' && ok "pandas + matplotlib: groupby + chart.png" || bad "pandas/matplotlib"
import matplotlib; matplotlib.use("Agg")
import pandas as pd, matplotlib.pyplot as plt, os
df = pd.DataFrame({"group": ["a", "a", "b"], "n": [1, 2, 3]})
g = df.groupby("group")["n"].sum(); assert g.to_dict() == {"a": 3, "b": 3}
ax = g.plot.bar(); ax.figure.savefig("chart.png"); assert os.path.getsize("chart.png") > 1000
EOF

cd / && rm -rf "$T"
exit $fail
