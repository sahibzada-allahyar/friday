#!/bin/bash
# Optional research tool. Supply a single URL you have permission to download.
set -euo pipefail
if [[ $# != 2 || -z $1 || $2 != https://* ]]; then
    echo "Usage: $0 output-directory permitted-https-url" >&2
    exit 2
fi
mkdir -p -- "$1"
yt-dlp --ignore-config --no-playlist --no-overwrites --continue --retries 3 \
    -f 'bv[height<=1080][ext=mp4]+ba[ext=m4a]/b[height<=1080][ext=mp4]/bv+ba/b' \
    --merge-output-format mp4 -P "$1" -o '%(title)s [%(id)s].%(ext)s' -- "$2"
