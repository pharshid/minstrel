#!/usr/bin/env python3
"""Build a standalone ARMv7 sample scheduling experiment; source audio stays local."""
import argparse
import plistlib
import struct
import subprocess
import wave
import zipfile
from pathlib import Path
p=argparse.ArgumentParser(description=__doc__)
p.add_argument("epub",type=Path)
p.add_argument("build",type=Path)
a=p.parse_args()
tool=Path.home()/"tools/ipad-reader-build"
cc=tool/"toolchain/linux/iphone/bin/clang"
sdk=tool/"sdk/iPhoneOS10.3.sdk"
app=a.build/"Payload/SchedulerProbe.app"
app.mkdir(parents=True,exist_ok=True)
for name,value in (("marker-a",4096),("marker-b",-4096)):
    with wave.open(str(app/(name+".wav")),"wb") as w:
        w.setparams((1,2,44100,44100,"NONE","not compressed"))
        w.writeframes(struct.pack("<h",value)*44100)
with zipfile.ZipFile(a.epub) as z:
    # Two real narration files from different parts of this local fixture.
    for out,member in (("compressed-a","epub/Audio/000-opening.m4a"),("compressed-b","epub/Audio/123-chapter-122.m4a")):
        (app/(out+".m4a")).write_bytes(z.read(member))
base=[str(cc),"-target","armv7-apple-ios8.0","-isysroot",str(sdk)]
obj=a.build/"main.o"
subprocess.run(base+["-fobjc-arc","-fblocks","-O2","-Wno-deprecated-declarations","-c",str(Path(__file__).with_name("main.m")),"-o",str(obj)],check=True)
subprocess.run(base+["-framework","Foundation","-framework","UIKit","-framework","CoreGraphics","-framework","AVFoundation","-framework","CoreMedia","-framework","AudioToolbox",str(obj),"-o",str(app/"SchedulerProbe")],check=True)
info={"CFBundleExecutable":"SchedulerProbe","CFBundleIdentifier":"local.dev.minstrelscheduler","CFBundleName":"SchedulerProbe","CFBundleDisplayName":"Scheduler Probe","CFBundleVersion":"1","CFBundleShortVersionString":"0.1","CFBundlePackageType":"APPL","MinimumOSVersion":"8.0","UIDeviceFamily":[2],"UIFileSharingEnabled":True}
(app/"Info.plist").write_bytes(plistlib.dumps(info))
subprocess.run([str(tool/"ldid"),"-S","-Hsha1",str(app/"SchedulerProbe")],check=True)
ipa=a.build/"SchedulerProbe.ipa"
with zipfile.ZipFile(ipa,"w",compression=zipfile.ZIP_DEFLATED) as z:
    for f in app.iterdir():z.write(f,f.relative_to(a.build))
print(ipa)
