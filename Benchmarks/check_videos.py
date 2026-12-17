#!/usr/bin/env python3
"""Check the eight requested public YouTube files. Requires ffprobe and ffmpeg."""
from pathlib import Path
from hashlib import sha256
import argparse
import json
import subprocess

EXPECTED = {"PTuBIC_1tmc": 140, "suIHOhNhgao": 1393, "UzjtndHScKc": 713,
            "ku-poG2uOuQ": 584, "nZ7w6HxRoNU": 1155, "Skj8yOAGEPI": 364,
            "xPQhHj4Gprw": 1706, "UJMrCTgJi0I": 1509}
p = argparse.ArgumentParser(description=__doc__)
p.add_argument("videos", type=Path, help="Directory containing the yt-dlp MP4 files")
p.add_argument("--full", action="store_true", help="Decode all frames, which may take several minutes")
args = p.parse_args()
rows = []
for vid, seconds in EXPECTED.items():
    found = list(args.videos.glob('*' + vid + '*.mp4'))
    row = dict(id=vid, source='https://www.youtube.com/watch?v=' + vid, reported_s=seconds)
    rows.append(row)
    if len(found) != 1:
        row.update(error=f"Expected one MP4, found {len(found)}", ok=False)
        continue
    file = found[0]
    digest = sha256()
    with file.open('rb') as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b''):
            digest.update(chunk)
    row.update(filename=file.name, bytes=file.stat().st_size, sha256=digest.hexdigest())
    info = json.loads(subprocess.check_output([
        'ffprobe', '-v', 'error', '-count_packets', '-show_entries',
        'stream=codec_type,codec_name,width,height,start_time,duration,nb_read_packets',
        '-of', 'json', str(file)]))
    tracks = info['streams']
    row['tracks'] = tracks
    kinds = [t['codec_type'] for t in tracks]
    complete = all(abs(float(t['duration']) - seconds) <= 1.1 and int(t['nb_read_packets']) > 0
                   for t in tracks if t['codec_type'] in ('video', 'audio'))
    ok = 'video' in kinds and 'audio' in kinds and complete
    if ok:
        offsets = [None] if args.full else [0, seconds // 2, max(0, seconds - 2)]
        for offset in offsets:
            clip = [] if offset is None else ['-ss', str(offset), '-t', '1']
            r = subprocess.run(['ffmpeg', '-nostdin', '-v', 'error', '-xerror',
                                '-threads', '2', *clip, '-i', str(file), '-map',
                                '0:v:0', '-map', '0:a:0', '-f', 'null', '-'])
            if r.returncode:
                ok = False
                break
        row['decode'] = 'full' if args.full else 'one-second samples at start, midpoint and near end'
    row['ok'] = ok
print(json.dumps(rows, indent=2, ensure_ascii=False))
raise SystemExit(0 if all(r['ok'] for r in rows) else 1)
