#!/usr/bin/env python3
"""Build a device regression harness against the production playback backends."""
import argparse
import plistlib
import struct
import subprocess as sp
import wave
import zipfile
from pathlib import Path
p=argparse.ArgumentParser(description=__doc__)
p.add_argument("epub",type=Path)
p.add_argument("build",type=Path)
a=p.parse_args()
here=Path(__file__).resolve().parent
native=here.parents[1]
tool=Path.home()/"tools/ipad-reader-build"
cc=tool/"toolchain/linux/iphone/bin/clang"
sdk=tool/"sdk/iPhoneOS10.3.sdk"
app=a.build/"Payload/PlaybackValidation.app"
app.mkdir(parents=True,exist_ok=True)
def sample(i,b,c):
    if b:return (-8192+(i%227)*8) if c==0 else (8192-(i%241)*8)
    return (4096+(i%251)*8) if c==0 else (-4096+(i%239)*8)
for name,b,rate in (("marker-a",False,44100),("marker-b",True,44100),("marker-c",False,44100),("marker-mixed",True,48000)):
    with wave.open(str(app/(name+".wav")),"wb") as w:
        w.setparams((2,2,rate,rate,"NONE","not compressed"))
        w.writeframes(b"".join(struct.pack("<hh",sample(i,b,0),sample(i,b,1)) for i in range(rate)))
with zipfile.ZipFile(a.epub) as z:
    for out,member in (("compressed-a","epub/Audio/000-opening.m4a"),("compressed-b","epub/Audio/123-chapter-122.m4a")):
        (app/(out+".m4a")).write_bytes(z.read(member))
base=[str(cc),"-target","armv7-apple-ios8.0","-isysroot",str(sdk),"-I"+str(native)]
sources=[here/"main.m",native/"RBPlaybackSession.m",native/"RBAudioPlayerBackend.m",native/"RBScheduledPlaybackBackend.m",native/"RBAudioSessionCoordinator.m",native/"RBMediaControls.m"]
objects=[]
for source in sources:
    obj=a.build/(source.stem+".o")
    result=sp.run(base+["-fobjc-arc","-fblocks","-O2","-Wno-deprecated-declarations","-Wno-incompatible-pointer-types","-c",str(source),"-o",str(obj)],text=True,stdout=sp.PIPE,stderr=sp.STDOUT)
    (a.build/(source.stem+".log")).write_text(result.stdout)
    if result.returncode:raise SystemExit(result.stdout)
    objects.append(str(obj))
link=base+["-Wl,-no_deduplicate"]
for name in ("Foundation","UIKit","CoreGraphics","AVFoundation","CoreMedia","AudioToolbox","MediaPlayer"):
    link+=["-framework",name]
sp.run(link+objects+["-o",str(app/"PlaybackValidation")],check=True)
info={"CFBundleExecutable":"PlaybackValidation","CFBundleIdentifier":"local.dev.minstrelplaybacktests","CFBundleName":"PlaybackValidation","CFBundleDisplayName":"Playback Tests","CFBundleVersion":"1","CFBundleShortVersionString":"0.1","CFBundlePackageType":"APPL","MinimumOSVersion":"8.0","UIDeviceFamily":[2],"UIFileSharingEnabled":True,"UIBackgroundModes":["audio"]}
(app/"Info.plist").write_bytes(plistlib.dumps(info))
sp.run([str(tool/"ldid"),"-S","-Hsha1",str(app/"PlaybackValidation")],check=True)
ipa=a.build/"PlaybackValidation.ipa"
with zipfile.ZipFile(ipa,"w",compression=zipfile.ZIP_DEFLATED) as z:
    for f in app.iterdir():z.write(f,f.relative_to(a.build))
print(ipa)
