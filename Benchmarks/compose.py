#!/usr/bin/env python3
"""Exercise three fields, correction and cancellation inside an isolated, non-networked WebKit window."""
import argparse,hashlib,json,os,subprocess,sys,tempfile
from pathlib import Path
from _trial import test_bundle, require_logs
folder=Path(__file__).resolve().parent
def fixture(tmp,menu=False,inspect=False):
    # Reuse the identical CSP-constrained, ephemeral WKWebView host and native event logger.
    src=(folder/'WebForm.swift').read_text()
    i=src.index('let page =')
    j=src.index('@MainActor final class Survey')
    html=(folder/'Composer.html').read_text()
    src=src[:i]+'let page = #"""\n'+html+'\n"""#\n\n'+src[j:]
    src=src.replace('width:650,height:340','width:710,height:466').replace('visible.midX-325','visible.midX-355')
    src=src.replace('["late","disabled","supersede","review"]','["mail"]')
    assert 'events:log,counts:count' in src
    src=src.replace('events:log,counts:count','values:state(),events:log,counts:count')
    if menu:
        src=src.replace('    let test=Survey(', """    let mainMenu=NSMenu()
    let mainItem=mainMenu.addItem(withTitle:"Takeoff Notebook",action:nil,keyEquivalent:"")
    mainItem.submenu=NSMenu(title:"Takeoff Notebook")
    let edit=NSMenu(title:"Edit")
    edit.addItem(withTitle:"Select All",action:#selector(NSText.selectAll(_:)),keyEquivalent:"a")
    mainMenu.addItem(withTitle:"Edit",action:nil,keyEquivalent:"").submenu=edit
    app.mainMenu=mainMenu
    let test=Survey(""")
    if inspect:
        src=src.replace(" zero=performance.now()", """ zero=performance.now()
 document.addEventListener('keydown',e=>{if (e.metaKey) record('shortcut-'+e.key,e)})
 document.addEventListener('selectionchange',()=>{const el=document.activeElement
 if(el && el.tagName==='TEXTAREA' && el.selectionStart!==el.selectionEnd)
 log.push({event:'selected',start:el.selectionStart,end:el.selectionEnd,t_ms:performance.now()-zero})
 })""")
    path=tmp/'Mail.swift'
    path.write_text(src)
    exe=tmp/'Takeoff Notebook'
    subprocess.run(['swiftc','-module-cache-path',str(Path(tempfile.gettempdir())/('takeoff-modules-%s'%os.getuid())),'-O',str(path),'-o',str(exe)],check=True)
    return exe
def score(dest):
    items=lambda f:[json.loads(line) for line in (dest/f).read_text().splitlines()]
    start,*native,summary=items('truth.jsonl')
    app=items('events.jsonl')
    changes=[r for r in summary['events'] if r['event']=='input']
    commands=[r for r in app if r['event']=='accepted']
    paid=json.loads((dest/'scenario.json').read_text()).get('cloud',False)
    observed=summary['values']
    goal=dict(recipient='ari@example.invalid',subject='Venue options',body='Meet Friday at Café Luna?')
    exact=observed==goal
    first=next((r for r in changes if all(r[k]==v for k,v in goal.items())),None)
    t0=commands[0]['uptime_ms']
    def bounds(r,t):
        return [round(start[k]*1000+r['t_ms']-t,2) for k in ('js_zero_min_s','js_zero_max_s')] if r else None
    reviews=sum(1 for r in app if r['event']=='review_required')
    altered=bool(len(commands)>=4 and commands[3]['steering'])
    count=summary['counts']['send']
    ok=bool(first and exact and count==0 and not native and all(e['trusted'] for e in changes))
    if not paid:
        ok=ok and reviews==1 and altered and any(r.get('source')=='typed' and r['event']=='stopped' for r in app)
    else:
        ok=ok and any(r['event']=='finished' for r in app) and any(r['event']=='model_request' for r in app)
    return dict(app=(dest/'binary.sha256').read_text().strip(),model=paid,expected=goal,observed=observed,changes=len(changes),
        edited_fields=sorted(set(e['field'] for e in changes)),native_pointer_down=len(native),mock_send=count,
        first_exact_ms=bounds(first,t0),steered_while_typing=altered,review_count=reviews,
        correction_to_exact_ms=bounds(first,commands[3]['uptime_ms']) if altered else None,
        errors=[e['reason'] for e in app if e['event']=='error'],passed=ok)
if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('destination',type=Path)
    p.add_argument('--app',type=test_bundle,help='Run with build-tests/Takeoff.app. Omit to score an existing trial.')
    p.add_argument('--cloud',action='store_true',help='Use the paid visual test with generated window content.')
    p.add_argument('--menu',action='store_true',help='Add the standard AppKit Edit > Select All menu item to the disposable web host.')
    p.add_argument('--trace',action='store_true',help='Trace selection ranges and meta-key events in the disposable web page.')
    args=p.parse_args()
    if args.app:
        out=args.destination
        out.mkdir(parents=True,exist_ok=False)
        with tempfile.TemporaryDirectory() as d:
            exe=fixture(Path(d),args.menu,args.trace)
            (out/'variant.json').write_text(json.dumps(dict(menu=args.menu,trace=args.trace))+'\n')
            (out/'fixture.sha256').write_text(hashlib.sha256(exe.read_bytes()).hexdigest()+'\n')
            scenario=folder/('compose-visual.json' if args.cloud else 'compose.json')
            subprocess.run([sys.executable,str(folder/'run.py'),str(scenario),str(out),
                '--text','mail','--app',str(args.app),'--fixture',str(exe)],check=True,stdout=subprocess.PIPE)
        (out/'score.json').write_text(json.dumps(score(out),indent=2,ensure_ascii=False)+'\n')
    require_logs(args.destination)
    print(json.dumps(score(args.destination),indent=2,ensure_ascii=False))
