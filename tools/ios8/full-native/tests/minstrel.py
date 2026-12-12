"""Run Minstrel Checks suites on a paired USB iPad. No network listener."""
import argparse
import asyncio
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import sys
import time
import uuid

import minstrel_launch
from minstrel_usb import BUILD, VERSION, connect

SUITES=json.loads(Path(__file__).with_name("minstrel-suites.json").read_text())
READY="minstrel-ready.json"
STATUS="minstrel-status.json"
REQUEST="minstrel-request.json"


def require(condition, reason):
    if not condition:
        raise RuntimeError(reason)


def write_json(path, value):
    temp=path.with_suffix(".tmp")
    temp.write_text(json.dumps(value,indent=2,sort_keys=True)+"\n")
    temp.replace(path)


async def read_json(usb, name):
    for attempt in range(4):
        try:
            data=await usb.read(name)
            break
        except FileNotFoundError:
            return {}
        except ValueError as exc:
            # Heartbeats and status are atomically replaced while AFC reads.
            # Never relax integrity checks on completed reports or requests.
            if (name not in (READY,STATUS) or str(exc)!="File changed during AFC read" or attempt==3):
                raise
            await asyncio.sleep(.075)
    require(len(data)<65536,"Invalid response length")
    value=json.loads(data)
    require(isinstance(value,dict),"Invalid response")
    return value


async def heartbeat(usb, timeout=6, previous=None):
    """Require two advances in one session, independent of clock skew."""
    deadline=time.monotonic()+timeout
    session=None
    sequence=None
    advances=0
    while time.monotonic()<deadline:
        state=await read_json(usb,READY)
        if (state.get("version")==VERSION and state.get("session") and
                state["session"]!=previous and isinstance(state.get("sequence"),int)):
            if state["session"]!=session:
                session,sequence,advances=state["session"],state["sequence"],0
            elif state["sequence"]>sequence:
                sequence=state["sequence"]
                advances+=1
                if advances>=2:
                    return state
        await asyncio.sleep(.35)
    return None


async def start(usb, opts, folder, previous=None):
    log=folder/("launch-"+str(uuid.uuid4())+".log")
    kwargs=dict(backend=opts.backend, image=opts.image, signature=opts.signature)
    process=await asyncio.to_thread(minstrel_launch.launch, usb.udid, usb.os,
                                    ["--minstrel-remote"], log, **kwargs)
    state=await heartbeat(usb,18,previous)
    if state is None:
        raise RuntimeError("No fresh heartbeat from Minstrel Checks. See "+str(log))
    if process.poll() not in (0,None):
        raise RuntimeError("Launch failed. See "+str(log))
    return state


def verify_receipt(status, request, session, source):
    require(all(status.get(k)==v for k,v in request.items()),"Mismatched response")
    require(status.get("session")==session,"Response belongs to another process")
    require(status.get("state")=="finished","Validation has not finished")
    report="minstrel-"+request["id"]+".plist"
    require(status.get("report")==report and status.get("sourceReport")==source,
            "Unexpected report name")
    return report


def verify_report(raw, status):
    require(len(raw)==status.get("bytes") and hashlib.sha256(raw).hexdigest()==status.get("sha256"),
            "Report length or digest mismatch")
    report=plistlib.loads(raw)
    require(isinstance(report,dict),"Malformed property list")
    return report


def failed_checks(data, prefix=""):
    failed=[]
    if isinstance(data,dict):
        if data.get("ok") in (False,0):
            failed.append(prefix+"ok")
        for key,value in data.items():
            if key=="checks" and isinstance(value,dict):
                failed.extend(prefix+"checks."+k for k,v in value.items() if v in (False,0))
            if isinstance(value,dict):
                failed.extend(failed_checks(value,prefix+key+"."))
    return failed


def last_page_ink(raw):
    """Check the four lines in the isolated page-last fixture on iOS 6."""
    # The iPad's big-endian TIFF is exactly an eight-byte header, 24
    # contiguous strips of 32 rows of 1024 RGBA pixels, and a 370-byte
    # directory (orientation 1). Pin the header *and* complete directory,
    # including offsets, strides and bit depths. Never parse arbitrary TIFF
    # offsets or apply landscape coordinates to an unfamiliar screenshot.
    end=8+1024*768*4
    if (len(raw)!=end+370 or hashlib.sha256(raw[:8]+raw[end:]).hexdigest()!=
            "c870e2d89869835e624a1b5d62b5ced6c22b0833513ddaab33f6db1b4cd844d9"):
        return {"state":"unassessed","reason":"Unsupported screenshot layout"}

    def band(top,bottom):
        dark=rows=0
        for y in range(top,bottom):
            offset=8+4*(y*1024+48)
            row=raw[offset:offset+4*928]
            # Integer BT.601 luma, rounded to the nearest byte, below 150.
            n=sum(19595*r+38470*g+7471*b < 150*65536-32768
                  for r,g,b in zip(row[0::4],row[1::4],row[2::4]))
            dark+=n
            rows+=n>50
        return {"darkPixels":dark,"inkRows":rows}

    # The measured good frame had 6729 and 6756 dark pixels. A clip after
    # y=117 left 6485 in the first band and none in the second. Require both,
    # allowing antialiasing variance but excluding solid blocks and thin rules.
    upper,lower=band(64,118),band(118,186)
    visible=all(4800<=b["darkPixels"]<=9400 and 18<=b["inkRows"]<=40 for b in (upper,lower))
    opaque=raw[11:end:4]==b"\xff"*(1024*768)
    return {"state":"sufficient" if visible and opaque else "failed",
            "upper":upper,"lower":lower,"opaque":opaque}


async def capture(usb, request, session, folder, measurements=None):
    """Only keep an image bracketed by live Checks foreground heartbeats."""
    from pymobiledevice3.services.screenshot import ScreenshotService

    def live(tick):
        return (tick and tick.get("version")==VERSION and tick.get("busy") and
                tick.get("id")==request["id"] and tick.get("session")==session)
    before=await heartbeat(usb,4)
    require(live(before),"No matching live foreground preview")
    async with ScreenshotService(usb._device) as screen:
        raw=await asyncio.wait_for(screen.take_screenshot(),3)
    after=await read_json(usb,READY)
    deadline=time.monotonic()+2
    while live(after) and after["sequence"]<=before["sequence"] and time.monotonic()<deadline:
        await asyncio.sleep(.2)
        after=await read_json(usb,READY)
    require(live(after) and after["sequence"]>before["sequence"],"Lost foreground preview")
    status=await read_json(usb,STATUS)
    require(status.get("state")=="observing" and status.get("session")==session and
            all(status.get(k)==v for k,v in request.items()),"Observation expired")
    ext="png" if raw.startswith(b"\x89PNG\r\n\x1a\n") else "tiff" if raw[:4] in (b"II*\0",b"MM\0*") else None
    require(ext and 256<len(raw)<32*1024*1024,"Unexpected screenshot data")
    (folder/("screen."+ext)).write_bytes(raw)
    if (measurements is not None and request["suite"]=="preview-page-last" and
            (getattr(usb,"model",None),getattr(usb,"os",None))==("iPad2,6","6.1.3")):
        measurements["lastPageInk"]=last_page_ink(raw)
    return hashlib.sha256(raw).hexdigest()


async def execute(usb, spec, ready, output, opts):
    name=spec["name"]
    print("Running",name,flush=True)
    require(ready and not ready.get("busy",True) and not ready.get("blocked",True),
            "No idle foreground validation runner")
    request={"version":VERSION,"suite":name,"id":str(uuid.uuid4())}
    folder=output/(name+"-"+request["id"])
    folder.mkdir(mode=0o700)
    write_json(folder/"request.json",request)
    names=await usb.listdir()
    require(REQUEST not in names,"A request is already queued")
    if spec["report"] in names:
        (folder/"previous.plist").write_bytes(await usb.read(spec["report"]))
    if spec["group"]=="background":
        field="audiobook" if name.startswith("audiobook") else "listening" if name.startswith("listening") else "lifecycle"
        progress="native-"+field+"-progress.plist"
        if progress in names:
            (folder/"previous-progress.plist").write_bytes(await usb.read(progress))
    temp="minstrel-"+request["id"]+".tmp"
    await usb.write(temp,json.dumps(request).encode())
    await usb.rename(temp,REQUEST)
    session=ready["session"]
    began=time.monotonic()
    observed=None
    measurements={}
    capture_error=None
    restarted=False
    recent=began
    sequence=ready["sequence"]
    while time.monotonic()-began<spec["timeout"]+55:
        await asyncio.sleep(.55)
        current=await read_json(usb,STATUS)
        if current.get("id")==request["id"]:
            require(current.get("suite")==name and current.get("version")==VERSION,
                    "Unexpected request acknowledgement")
            if current.get("state")=="restarting" and not restarted:
                require(spec["group"]=="cold" and current.get("session")==session,
                        "Unexpected application restart")
                await asyncio.sleep(1.3)
                fresh=await start(usb,opts,folder,session)
                session=fresh["session"]
                sequence=fresh["sequence"]
                recent=time.monotonic()
                restarted=True
                continue
            if current.get("state")=="observing" and not observed and not capture_error:
                require(spec["group"]=="observation" and opts.with_observations and
                        current.get("session")==session,"Unexpected foreground observation")
                try:
                    observed=await asyncio.wait_for(capture(usb,request,session,folder,measurements),9)
                except Exception as exc:
                    capture_error=type(exc).__name__+": "+str(exc)[:180]
                continue
            if current.get("state")=="error":
                write_json(folder/"status.json",current)
                raise RuntimeError(current.get("detail","Validation failed"))
            if current.get("state")=="finished":
                require(spec["group"]!="cold" or restarted,"A cold check requires a fresh process")
                filename=verify_receipt(current,request,session,spec["report"])
                raw=await usb.read(filename)
                result=verify_report(raw,current)
                (folder/"report.plist").write_bytes(raw)
                write_json(folder/"status.json",current)
                failed=failed_checks(result)
                if spec["group"]=="background" and progress in await usb.listdir():
                    (folder/"progress.plist").write_bytes(await usb.read(progress))
                if name=="text" and result.get("ok"):
                    playback=await usb.read("native-text-playback.plist")
                    (folder/"playback.plist").write_bytes(playback)
                    precursor=plistlib.loads(playback)
                    if not (precursor.get("ok") and result.get("runID") and
                            result.get("runID")==precursor.get("runID")):
                        failed.append("playback")
                if name.endswith("-seed") and not result.get("readyForProcessTermination"):
                    failed.append("readyForProcessTermination")
                outcome="passed" if result.get("ok") in (1,True) and not failed else "failed"
                if spec["group"]=="observation":
                    expected=(result.get("observationOnly") and result.get("preview")==name[8:]
                              if name.startswith("preview-") else
                              result.get("ok") and result.get("mode")=="catalog-observation")
                    # Pixel evidence can disprove a successful layout report.
                    # Sufficient ink cannot turn an observation into a pass.
                    if observed and measurements.get("lastPageInk",{}).get("state")=="failed":
                        failed.append("lastPageInk")
                    outcome="captured" if observed and expected and not failed else "failed"
                    if not observed:
                        failed.append("screenshot")
                    if not expected:
                        failed.append("expectedView")
                if result.get("unavailable"):
                    outcome="unavailable"
                summary=dict(name=name,state=outcome,id=request["id"],session=session,
                             pid=current.get("pid"),sha256=current["sha256"],
                             seconds=round(time.monotonic()-began,2),failed=failed)
                if observed:
                    summary["screenSHA256"]=observed
                    summary.update(measurements)
                if capture_error:
                    summary["error"]=capture_error
                if result.get("error"):
                    summary["error"]=str(result["error"])[:320]
                write_json(folder/"result.json",summary)
                return summary
        tick=await read_json(usb,READY)
        if tick.get("session")==session and tick.get("sequence",0)>sequence:
            sequence=tick["sequence"]
            recent=time.monotonic()
        stall=235 if spec["group"]=="background" else 45
        if time.monotonic()-recent>stall:
            raise RuntimeError(f"No advancing app heartbeat in {stall} seconds. Check foreground state and crash reports.")
    raise TimeoutError("No matching completion for "+name)

async def dispatch(usb, opts, root):
    info=await usb.info()
    write_json(root/"device.json",info)
    print("Device",json.dumps(info),flush=True)
    if opts.action=="install":
        receipt=await usb.install(opts.ipa,opts.sha256,root/"backups")
        write_json(root/"install.json",receipt)
        print("Installed",receipt["after"])
        return 0
    if opts.action=="status":
        if info["version"]==VERSION:
            state=await heartbeat(usb,4)
            print(json.dumps(state) if state else "No active USB test runner.")
        return 0
    require((info["version"],info["build"])==(VERSION,BUILD),"Install the matching isolated validation bundle first.")
    if opts.action=="reports":
        backed=await usb.backup(root/"reports")
        write_json(root/"reports.json",backed)
        print("Saved",len(backed["files"]),"validation files in",backed["directory"])
        return 0
    ready=await heartbeat(usb,4)
    if opts.action=="fixtures":
        require(not ready or not ready.get("busy",True),"Runner is busy")
        source=opts.directory
        entries=json.loads((source/"manifest.json").read_text())["documents"]
        paths=[]
        for entry in entries:
            name=entry["name"]
            require(Path(name).name==name and name.startswith("Minstrel-"),"Invalid fixture name")
            path=source/name
            require(not path.is_symlink() and path.is_file() and path.stat().st_size==entry["bytes"],
                    "Expected regular fixture with matching length")
            require(hashlib.sha256(path.read_bytes()).hexdigest()==entry["sha256"],"Fixture digest mismatch")
            paths.append(path)
        result=await usb.push_fixtures(paths,root/"backups")
        write_json(root/"fixtures.json",result)
        print("Transferred",len(result["written"]),"unchanged",len(result["unchanged"]))
        return 0
    if not ready:
        require(not opts.foreground_only,"Open Minstrel Checks and leave it in front.")
        prior=await read_json(usb,READY)
        ready=await start(usb,opts,root,prior.get("session"))
    require(not ready.get("blocked"),"The previous suite did not stop cleanly. Restart Minstrel Checks.")
    print("Live session",ready["session"],"pid",ready["pid"],flush=True)
    if opts.action=="launch":
        write_json(root/"launch.json",ready)
        return 0

    plan=SUITES if opts.names==["all"] else [next(s for s in SUITES if s["name"]==name) for name in opts.names]
    summary={"device":info,"version":VERSION,"results":[]}
    def record(row):
        summary["results"].append(row)
        write_json(root/"summary.json",summary)
        print(row["name"],row["state"],row.get("error","")," ".join(row.get("failed",[])[:5]),flush=True)
    for spec in plan:
        name,group=spec["name"],spec["group"]
        reason=None
        if group=="observation":
            if not opts.with_observations:
                reason="System screenshot collection requires --with-observations."
        elif group not in ("automatic","cold","background"):
            reason=spec["notes"]
        elif opts.foreground_only and group=="cold":
            reason="This test needs a fresh process."
        elif group=="background" and not opts.with_background:
            reason="Install the isolated countdown companion and use --with-background."
        if reason:
            record(dict(name=name,state="not_run",group=group,reason=reason))
            continue
        try:
            if summary["results"]:
                ready=await heartbeat(usb,6)
            result=await execute(usb,spec,ready,root,opts)
            record(dict(result,group=group))
        except Exception as exc:
            record(dict(name=name,state="error",group=group,error=str(exc)[:280]))
            # Stop on protocol errors. Never overlap distinct suites or retry
            # an interrupted write against a different application instance.
            raise
    results=summary["results"]
    counts={s:sum(row["state"]==s for row in results) for s in sorted({r["state"] for r in results})}
    print(json.dumps(counts))
    summary["counts"]=counts
    write_json(root/"summary.json",summary)
    return 1 if counts.get("failed") else 2 if counts.get("unavailable") or counts.get("not_run") or counts.get("captured") else 0


def parse():
    cli=argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--udid",help="Required only when more than one paired USB device is attached")
    cli.add_argument("--output",type=Path,required=True,help="Parent directory for new private run records")
    cli.add_argument("--image",type=Path,help="DeveloperDiskImage.dmg from matching DeviceSupport folder")
    cli.add_argument("--signature",type=Path,help="Corresponding DeveloperDiskImage.dmg.signature")
    cli.add_argument("--backend",choices=("classic","dvt","idevicedebug","auto"),default="auto")
    cli.add_argument("--foreground-only",action="store_true",help="Use an already running validation app")
    command=cli.add_subparsers(dest="command",required=True)
    dev=command.add_parser("device").add_subparsers(dest="action",required=True)
    for name in ("status","reports","launch"):
        dev.add_parser(name)
    install=dev.add_parser("install")
    install.add_argument("ipa",type=Path)
    install.add_argument("--sha256",required=True)
    dev.add_parser("fixtures").add_argument("directory",type=Path)
    test=command.add_parser("test")
    test.set_defaults(action="test")
    test.add_argument("--with-observations",action="store_true",help="Save system screenshots of the test app for visual review")
    test.add_argument("--with-background",action="store_true",help="Allow timed switches to the installed test companion")
    test.add_argument("names",nargs="+",choices=["all"]+[s["name"] for s in SUITES])
    opts=cli.parse_args()
    if opts.command=="test" and "all" in opts.names and opts.names!=["all"]:
        cli.error("Pass all by itself.")
    return opts


async def main():
    opts=parse()
    os.umask(0o077)
    root=opts.output/(time.strftime("%Y%m%d-%H%M%S")+"-"+uuid.uuid4().hex[:8])
    root.mkdir(mode=0o700,parents=True)
    print("Run",root,flush=True)
    async with connect(opts.udid) as usb:
        return await dispatch(usb,opts,root)


if __name__=="__main__":
    try:
        sys.exit(asyncio.run(main()))
    except Exception as exc:
        print(type(exc).__name__+": "+str(exc),file=sys.stderr)
        sys.exit(1)
