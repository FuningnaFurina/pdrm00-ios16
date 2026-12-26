#!/bin/bash
L=/mnt/c/Users/Elysia/Documents/deepseek-harness/default-workspace/hackios-pdrm00/logs/serial-root26.txt
echo "=== around display on (7020-7060)"
sed -n '7020,7060p' "$L"
echo "=== exec lines 6000-7050"
awk -F: '/^[0-9]+:exec /{ if ($1>=6000 && $1<=7050) print }' "$L" | head -60
echo "=== exec count"
grep -c '^exec ' "$L"
echo "=== exec after display on"
awk '/^exec /{ if (NR>7044) print NR": "$0 }' "$L" | head -30
echo "=== all exec w/ line numbers before 1200"
awk '/^exec /{ if (NR<1200) print NR": "$0 }' "$L" | head -40
echo "=== tail"
tail -n 5 "$L"
wc -l "$L"
