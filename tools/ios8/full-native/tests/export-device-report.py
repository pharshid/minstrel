#!/usr/bin/env python3
"""Read only named Minstrel test reports; fail clearly instead of reusing stale data."""
import argparse
import asyncio
import datetime
import json
import plistlib
import sys
from pathlib import Path
from pymobiledevice3.lockdown import create_using_usbmux
from pymobiledevice3.services.house_arrest import HouseArrestService
p=argparse.ArgumentParser(description=__doc__)
p.add_argument("--bundle",default="local.dev.minstreltext",choices=("local.dev.minstreltext","local.dev.minstreltext.validation","local.dev.minstrelplaybacktests"))
p.add_argument("--output",type=Path,required=True)
p.add_argument("--expect-run-id",help="Refuse a stale report before replacing local evidence")
p.add_argument("--expect-mode",help="Require this validation mode in the report")
p.add_argument("names",nargs="+")
a=p.parse_args()
def encode(value):
    if isinstance(value,(datetime.datetime,datetime.date)):return value.isoformat()
    if isinstance(value,bytes):return {"byteCount":len(value)}
    raise TypeError(type(value).__name__)
async def main():
    a.output.mkdir(parents=True,exist_ok=True)
    async with await create_using_usbmux(connection_type="USB",autopair=False) as lockdown:
        async with await HouseArrestService.create(lockdown=lockdown,bundle_id=a.bundle,documents_only=True) as files:
            for name in a.names:
                if not name.startswith("native-") or "/" in name or "\\" in name:raise ValueError("Expected a named native test report")
                if name.endswith(".png"):
                    data=await files.get_file_contents("/Documents/"+name)
                    (a.output/name).write_bytes(data)
                    print(json.dumps({"image":name,"readFromDevice":True,"bytes":len(data)}))
                    continue
                if name.endswith(".plist"):name=name[:-6]
                data=await files.get_file_contents("/Documents/"+name+".plist")
                result=plistlib.loads(data)
                if a.expect_run_id and result.get("runID")!=a.expect_run_id:
                    raise RuntimeError("Stale report: expected run %s, received %s" % (a.expect_run_id,result.get("runID")))
                if a.expect_mode and result.get("mode")!=a.expect_mode:
                    raise RuntimeError("Wrong validation mode: expected %s, received %s" % (a.expect_mode,result.get("mode")))
                (a.output/(name+".plist")).write_bytes(data)
                (a.output/(name+".json")).write_text(json.dumps(result,indent=2,default=encode),encoding="utf-8")
                brief={k:v for k,v in result.items() if k not in ("perChapter","chapters","resources")}
                print(json.dumps({"report":name,"readFromDevice":True,"bytes":len(data),"result":brief},default=encode))
try:
    asyncio.run(main())
except Exception as error:
    print(json.dumps({"readFromDevice":False,"error":str(error)}),file=sys.stderr)
    raise SystemExit(1)
