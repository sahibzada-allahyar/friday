#!/usr/bin/env python3
"""Two paid visual trials on the generated Notebook, requiring opposite choices each time."""
from pathlib import Path
from _trial import TEST_APP, test_bundle
import argparse
import hashlib
import json
import os
import subprocess
import sys
import tempfile

parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('app', nargs='?', default=str(TEST_APP), type=test_bundle, help='Testing bundle (default: build-tests/Takeoff.app)')
parser.add_argument("output",type=Path,help="Fresh directory for both runs")
args=parser.parse_args()
folder=Path(__file__).resolve().parent
source=(folder/'Notebook.swift').read_text()
match='while used.contains(next)'
assert source.count(match)==1
args.output.mkdir(parents=True,exist_ok=False)
paths=[]
with tempfile.TemporaryDirectory() as directory:
    swift=Path(directory)/'Notebook.swift'
    fixture=Path(directory)/'Takeoff Notebook'
    for trial,final in enumerate((0,1),start=1):
        # The initial value is unconstrained. Only the two changes have fixed parity.
        condition=f' || (running && (Int(next)! % 2) != (used.count == 1 ? {1-final} : {final}))'
        swift.write_text(source.replace(match,match+condition))
        cache=Path(tempfile.gettempdir())/f'takeoff-modules-{os.getuid()}'
        subprocess.run(['swiftc','-O','-module-cache-path',str(cache),str(swift),'-o',str(fixture)],check=True)
        dest=args.output/str(trial)
        dest.mkdir()
        (dest/'fixture.sha256').write_text(hashlib.sha256(fixture.read_bytes()).hexdigest()+'\n')
        subprocess.run([sys.executable,str(folder/'run.py'),str(folder/'conditional.json'),str(dest),
                        '--fixture',str(fixture),'--app',str(args.app),'--change','2.8,5.6'],
                       check=True,stdout=subprocess.PIPE)
        paths.append(dest)
        print("Finished trial",trial,flush=True)
scores=subprocess.check_output([sys.executable,str(folder/'score_watch.py'),*map(str,paths)])
(args.output/'score.json').write_bytes(scores)
result=json.loads(scores)
assert [[int(c)%2 for c in r['observed_codes']] for r in result['runs']]==[[1,0],[0,1]]
print(scores.decode())
