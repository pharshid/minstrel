#!/usr/bin/env python3
"""Build the legacy Minstrel iOS application on Linux (armv7, iOS 8)."""
import argparse
import base64
import concurrent.futures
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
import tarfile
import xml.etree.ElementTree as ET
import zipfile

ROOT = Path(__file__).resolve().parents[2]
PINS = {
    "3.8.0": "QabDpmx+GFN3smVw+yhZBtebNBVHMkjqEwbMKrmKKYzpTZEGgErQ3pqgTOeoMT4cOagzYLEMfrYxrIm4ESCn5Q==",
    "4.3.1": "HxtmGXALsh28odDMRyAPTsEcKh8wPnRfTlk5cThBkwvA390eHxmU9fvvhSyrvJXBvB3KV9Aw+3md605vKhPEJA==",
}
NS = {"w":"http://www.w3.org/ns/widgets"}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--build", type=Path, default=Path.home()/"tools/minstrel-ios8-build")
parser.add_argument("--toolchain", type=Path, default=Path.home()/"tools/ipad-reader-build/toolchain/linux/iphone")
parser.add_argument("--sdk", type=Path, default=Path.home()/"tools/ipad-reader-build/sdk/iPhoneOS10.3.sdk")
parser.add_argument("--signer", type=Path, default=Path.home()/"tools/ipad-reader-build/ldid")
parser.add_argument("--cordova", choices=[*PINS,"native"], default="3.8.0")
parser.add_argument("--bundle-id", default="it.readbeyond.minstrel", help="Separate bundle ID for test installs")
parser.add_argument("--smoke-test",action="store_true",help="Include the opt-in device smoke test")
parser.add_argument("--jobs", type=int, default=min(8,os.cpu_count() or 2))
args = parser.parse_args()
build=args.build.resolve()
deps=build/"deps"
deps.mkdir(parents=True,exist_ok=True)
if args.cordova!="native":
    package=deps/("cordova-ios-"+args.cordova+".tgz")
    if not package.is_file():
        subprocess.run(["npm","pack","cordova-ios@"+args.cordova,"--ignore-scripts","--silent"], cwd=deps,check=True)
    if base64.b64encode(hashlib.sha512(package.read_bytes()).digest()).decode()!=PINS[args.cordova]:
        raise SystemExit("Cordova dependency integrity mismatch")
    cordova=deps/("cordova-ios" if args.cordova=="3.8.0" else "cordova-ios-"+args.cordova)
    if not (cordova/"CordovaLib/cordova.js").is_file():
        with tarfile.open(package) as t:
            t.extractall(deps,filter="data")
        (deps/"package").rename(cordova)
appsrc=ROOT/"cordova/src_minstrel"
plugins=ROOT/"cordova/src_plugins"
stage=build/"stage"
stage.mkdir(exist_ok=True)
app=stage/"Payload/Minstrel.app"
native=stage/"native"
objects=stage/"objects"
for directory in (app,native,objects):
    if directory.exists(): shutil.rmtree(directory)
    directory.mkdir(parents=True)
www=app/"www"
shutil.copytree(appsrc/"www",www)
if args.cordova=="native":
    host=ROOT/"tools/ios8/native"
    for f in host.iterdir():
        if f.suffix in (".m",".h"): shutil.copy2(f,native/f.name)
    (native/"main.m").write_text('#import "AppDelegate.h"\nint main(int argc,char **argv){@autoreleasepool{return UIApplicationMain(argc,argv,nil,NSStringFromClass([AppDelegate class]));}}\n')
    for f in www.glob("*.html"):
        f.write_text(f.read_text().replace('src="cordova.js"','src="native-bridge.js"'))
    shutil.copy2(host/"bridge.js",www/"native-bridge.js")
else:
    shutil.copy2(cordova/"CordovaLib/cordova.js",www/"cordova.js")
    # Flatten headers into the same include layout used by older plugins.
    (native/"Cordova").mkdir()
    for f in (cordova/"CordovaLib/Classes").rglob("*"):
        if f.suffix not in (".h", ".m", ".c"): continue
        dest=native/"Cordova"/f.name
        if dest.exists() and dest.read_bytes()!=f.read_bytes(): raise SystemExit("Cordova header collision: "+f.name)
        shutil.copy2(f,dest)
    for f in ("AppDelegate.m","MainViewController.m","MainViewController.h"):
        shutil.copy2(appsrc/"static/ios"/f,native/f)
if args.cordova=="4.3.1":
    f=native/"MainViewController.m"
    # Cordova 4 uses a separate navigation delegate. Move the view-load hook
    # onto its page-load notification; retain the UIWebView engine for now.
    source=f.read_text()
    source=source.replace("[super viewDidLoad];","[super viewDidLoad];\n    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(legacyPageLoaded:) name:CDVPageDidLoadNotification object:self.webView];")
    start=source.index("- (void)webViewDidFinishLoad:")
    end=source.index("// CUSTOM BEGIN\n// set orientation",start)
    source=source[:start]+"""- (void)legacyPageLoaded:(NSNotification *)notification
{
    self.webView.backgroundColor = [UIColor clearColor];
}
- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

"""+source[end:]
    start=source.index("- (BOOL) webView:(UIWebView*)theWebView shouldStartLoadWithRequest:")
    end=source.index("\n@end",start)
    source=source[:start]+source[end:]
    f.write_text(source)
if args.smoke_test:
    html=www/"epub.reader.html"
    hs=html.read_text()
    hs=hs.replace("<head>", "<head><script>window.legacyTestErrors=[];window.onerror=function(m,u,l){if(window.legacyTestErrors.length<20)window.legacyTestErrors.push(String(m)+' @ '+String(l));};</script>",1)
    html.write_text(hs)
    f=native/"MainViewController.m"
    source=f.read_text()
    source=source.replace('#import "MainViewController.h"','#import "MainViewController.h"\n#import "RBSound.h"\n#import <mach/mach.h>')
    if args.cordova=="native":
        source=source.replace('[web stringByEvaluatingJavaScriptFromString:[NSString stringWithFormat:@"if(window.MinstrelNative)MinstrelNative.connect(\'%@\')",self.token]];','[web stringByEvaluatingJavaScriptFromString:[NSString stringWithFormat:@"if(window.MinstrelNative)MinstrelNative.connect(\'%@\')",self.token]];\n    [self startLegacySmokeTest];')
    elif args.cordova=="4.3.1":
        source=source.replace('self.webView.backgroundColor = [UIColor clearColor];','self.webView.backgroundColor = [UIColor clearColor];\n    [self startLegacySmokeTest];')
    else: source=source.replace('return [super webViewDidFinishLoad:theWebView];','[super webViewDidFinishLoad:theWebView];\n    [self startLegacySmokeTest];\n    return;')
    marker='\n@end' if args.cordova!='native' else '\n@end'
    if args.cordova=='native':
        fixture_dir=app/"ArchiveTests"
        fixture_dir.mkdir()
        with zipfile.ZipFile(fixture_dir/"valid.zip","w") as fixture:
            fixture.writestr("text/chapter.xhtml","verified chapter")
            fixture.writestr("audio/chapter.m4a",b"synthetic audio")
        with zipfile.ZipFile(fixture_dir/"corrupt.zip","w") as fixture:
            fixture.writestr("text/chapter.xhtml","corrupted chapter")
        corrupt=fixture_dir/"corrupt.zip"
        raw=bytearray(corrupt.read_bytes())
        raw[30+len("text/chapter.xhtml")] ^= 1
        corrupt.write_bytes(raw)
        with zipfile.ZipFile(fixture_dir/"unsafe.zip","w") as fixture:
            fixture.writestr("../outside-test-root.txt","synthetic fixture")
        with zipfile.ZipFile(fixture_dir/"symlink.zip","w") as fixture:
            entry=zipfile.ZipInfo("link")
            entry.create_system=3
            entry.external_attr=0o120777<<16
            fixture.writestr(entry,"synthetic-target")
        source=source.replace('#import <mach/mach.h>','#import <mach/mach.h>\n'+(ROOT/"tools/ios8/native/RBArchiveSmoke.inc").read_text())
        index=source.rindex(marker)
        smoke=(ROOT/"tools/ios8/SmokeTest.inc").read_text()
        smoke=smoke.replace("started = YES;", """started = YES;
    NSString *report=[[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES) firstObject] stringByAppendingPathComponent:@".minstrel-archive-selftest.plist"];
    if([[[NSProcessInfo processInfo] arguments] containsObject:@"--archive-test"]){
        [RBArchiveSmoke() writeToFile:report atomically:YES];
    }""")
        source=source[:index]+'\n'+smoke+source[index:]
    else: source=source.replace('@end', (ROOT/"tools/ios8/SmokeTest.inc").read_text()+'\n@end',1)
    f.write_text(source)
if args.cordova!="native":
    template=cordova/"bin/templates/project/__PROJECT_NAME__"
    # Keep the custom import / lifecycle delegate. Cordova 4's template
    # subclasses CDVAppDelegate, while our delegate implements its own window.
    if args.cordova=="4.3.1":
        legacy=ROOT/"cordova/src_minstrel/static/ios"
        # The legacy template's header expresses the required ownership.
        (native/"AppDelegate.h").write_text('#import <UIKit/UIKit.h>\n#import <Cordova/CDVViewController.h>\n@interface AppDelegate : NSObject <UIApplicationDelegate>\n@property (nonatomic, strong) UIWindow *window;\n@property (nonatomic, strong) CDVViewController *viewController;\n@end\n')
    else: shutil.copy2(template/"Classes/AppDelegate.h",native/"AppDelegate.h")
    shutil.copy2(template/"main.m",native/"main.m")
# Flatten the legacy source tree's Xcode-generated header placement.
plugin_native=native/"Plugins"; plugin_native.mkdir()
modules=[]
metadata={}
features={"LocalStorage":"CDVLocalStorage"}
for plug in sorted(plugins.iterdir()):
    if not (plug/"plugin.xml").is_file(): continue
    root=ET.parse(plug/"plugin.xml").getroot()
    pid=root.get("id")
    metadata[pid]=root.get("version")
    for mod in root.findall("{*}js-module") if args.cordova=="native" else root.findall(".//{*}js-module"):
        src=mod.get("src"); ident=pid+"."+mod.get("name")
        if args.cordova=="native":
            if mod.get("name") not in ("Commander","Librarian","Unzipper","MediaRB","MediaErrorRB"): continue
            code=(plug/src).read_text()
            code=code.replace("cordova.exec(","MinstrelNative.exec(")
            if mod.get("name")=="MediaRB":
                start=code.index("var argscheck =")
                end=code.index("var mediaObjects",start)
                code=code[:start]+"""var argscheck={checkArgs:function(){}},utils={createUUID:function(){return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g,function(c){var r=Math.random()*16|0;return (c==='x'?r:(r&3|8)).toString(16);});}},exec=MinstrelNative.exec;
"""+code[end:]
                code=code[:code.index("if (cordova.platformId")]
            code=re.sub(r"module\.exports\s*=\s*([A-Za-z_$][\w$]*)\s*;", lambda m:"window."+mod.get("name")+" = "+m.group(1)+";", code)
            if "module.exports" in code or "require(" in code:
                raise SystemExit("Unresolved module dependency in "+ident)
            with (www/"native-bridge.js").open("a") as out: out.write("\n(function(){\n"+code+"\n}());\n")
            continue
        dest=www/"plugins"/pid/src
        dest.parent.mkdir(parents=True,exist_ok=True)
        dest.write_text("cordova.define("+json.dumps(ident)+", function(require, exports, module) {\n"+(plug/src).read_text()+"\n});\n")
        obj={"id":ident,"file":str(dest.relative_to(www)),"pluginId":pid}
        for tag in ("clobbers","merges","runs"):
            children=mod.findall("{*}"+tag)
            if children: obj[tag]=True if tag=="runs" else [x.get("target") for x in children]
        modules.append(obj)
    for platform in root.findall("{*}platform"):
        if platform.get("name")!="ios": continue
        for feat in platform.findall(".//{*}feature"):
            for param in feat.findall("{*}param"):
                if param.get("name")=="ios-package": features[feat.get("name")]=param.get("value")
        for entry in list(platform.findall("{*}source-file"))+list(platform.findall("{*}header-file")):
            src=plug/entry.get("src"); dest=plugin_native/src.name
            if dest.exists() and dest.read_bytes()!=src.read_bytes(): raise SystemExit("Header collision: "+src.name)
            shutil.copy2(src,dest)
if args.cordova!="native":
    (www/"cordova_plugins.js").write_text("cordova.define('cordova/plugin_list', function(require, exports, module) {\nmodule.exports = "+json.dumps(modules,indent=2)+";\nmodule.exports.metadata = "+json.dumps(metadata,indent=2)+";\n});\n")
for f in plugin_native.glob("*"):
    if f.suffix not in (".m",".h"): continue
    s=f.read_text(errors="surrogateescape").replace("../../Objective-Zip/","").replace("FIleInZipInfo.h","FileInZipInfo.h")
    if args.cordova=="native":
        s=re.sub(r'^#import <Cordova/[^>]+>.*$', '#import "RBService.h"', s, flags=re.M)
        for before,after in {"CDVPluginResult":"RBResult","CDVInvokedUrlCommand":"RBRequest","CDVCommandStatus_OK":"RBResultOK","CDVCommandStatus_ERROR":"RBResultError","CDVPlugin":"RBService","cordova.require('readbeyond-plugin-mediarb.MediaRB').onStatus":"MediaRB.onStatus"}.items():
            s=s.replace(before,after)
        s=re.sub(r' CDV_DEPRECATED\([^;]*\)', '',s)
    if args.cordova=="4.3.1" and f.name=="RBSound.m":
        # Unused imports removed in Cordova 4; command argumentAtIndex is already used.
        s=s.replace('#import <Cordova/NSArray+Comparisons.h>','').replace('#import <Cordova/CDVJSON.h>','')
    f.write_text(s,errors="surrogateescape")
if args.cordova=="native":
    shutil.copy2(ROOT/"tools/ios8/native/RBArchiveAdapter.inc",plugin_native/"RBUnzipper.m")
# Use the original config, dropping Android-only items and restricting remote
# Cordova navigation. EPUB scripts remain disabled by default.
original=ET.parse(appsrc/"config.xml").getroot()
config=ET.Element("widget",{"id":args.bundle_id,"version":"3.0.1"})
for node in original:
    tag=node.tag.rsplit("}",1)[-1]
    if tag in ("name","description","author","content","preference"):
        n=ET.SubElement(config,tag,node.attrib);n.text=node.text
    if tag=="platform" and node.get("name")=="ios":
        for child in node:
            if child.tag.rsplit("}",1)[-1]=="preference": ET.SubElement(config,"preference",child.attrib)
for name,cls in features.items():
    f=ET.SubElement(config,"feature",{"name":name}); ET.SubElement(f,"param",{"name":"ios-package","value":cls})
if args.cordova=="4.3.1":
    for name,cls in (("HandleOpenUrl","CDVHandleOpenURL"),("IntentAndNavigationFilter","CDVIntentAndNavigationFilter"),("GestureHandler","CDVGestureHandler")):
        f=ET.SubElement(config,"feature",{"name":name})
        ET.SubElement(f,"param",{"name":"ios-package","value":cls})
        ET.SubElement(f,"param",{"name":"onload","value":"true"})
    ET.SubElement(config,"preference",{"name":"CordovaWebViewEngine","value":"CDVUIWebViewEngine"})
ET.ElementTree(config).write(app/"config.xml",encoding="utf-8",xml_declaration=True)
info=plistlib.loads((appsrc/"static/ios/Minstrel-Info.plist").read_bytes())
info.update(CFBundleExecutable="Minstrel",CFBundleName="Minstrel",CFBundleDisplayName=("Minstrel" if args.bundle_id=="it.readbeyond.minstrel" else ("Minstrel Native" if args.cordova=="native" else "Minstrel Lab")),CFBundleIdentifier=args.bundle_id,MinimumOSVersion="8.0",UIDeviceFamily=[1,2],CFBundleVersion="3.0.1",CFBundleShortVersionString="3.0.1")
for k in ("NSMainNibFile","NSMainNibFile~ipad"): info.pop(k,None)
(app/"Info.plist").write_bytes(plistlib.dumps(info))
for f in (appsrc/"res/icon/ios").glob("*.png"): shutil.copy2(f,app/f.name)
for f in (appsrc/"res/splash/ios").glob("*.png"): shutil.copy2(f,app/f.name)
shutil.copy2(ROOT/"LICENSE",app/"Minstrel-LICENSE.txt")
if args.cordova!="native":
    for n in ("LICENSE","NOTICE"): shutil.copy2(cordova/n,app/("Cordova-"+n+".txt"))
else:
    (app/"config.xml").unlink()
    for f in www.glob("cordova*.js"): f.unlink()
compiler=str(args.toolchain/"bin/clang")
base=[compiler,"-target","armv7-apple-ios8.0","-isysroot",str(args.sdk),"-fblocks","-O2","-I"+str(native),"-I"+str(native/"Cordova"),"-I"+str(plugin_native),"-Wno-deprecated-declarations","-Wno-incompatible-pointer-types","-Wno-nullability-completeness"]
# The trimmed SDK's text stubs omit public libc resolver symbols.
# Use the OS zlib, and compile MiniZip with portable private C helpers.
compat=plugin_native/"LegacyCCompat.c"
compat.write_text("""
#include <stddef.h>
#undef memcpy
__attribute__((visibility("hidden"))) void *memcpy(void *dst,const void *src,size_t n) {
    volatile unsigned char *d=dst; const volatile unsigned char *s=src;
    while(n--) *d++=*s++;
    return dst;
}
void *minstrel_memcpy(void *dst,const void *src,size_t n) {
    return memcpy(dst,src,n);
}
int minstrel_strcmp(const char *a,const char *b) {
    while(*a && *a==*b) { ++a; ++b; }
    return (unsigned char)*a-(unsigned char)*b;
}
""")
sources=sorted(native.rglob("*.m"))+[plugin_native/x for x in ("ioapi.c","unzip.c","zip.c","LegacyCCompat.c")]
print("Compiling",len(sources),"native source files",flush=True)
def compile_one(item):
    i,f=item
    o=objects/(str(i)+"-"+f.stem+".o")
    command=base.copy()
    if f.suffix==".m": command+=["-fobjc-arc","-include","UIKit/UIKit.h"]
    else: command+=["-fno-builtin","-Dmemcpy=minstrel_memcpy","-Dstrcmp=minstrel_strcmp"]
    result=subprocess.run(command+["-c",str(f),"-o",str(o)],stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
    (objects/(str(i)+"-"+f.stem+".log")).write_text(result.stdout)
    return (o,f,result.returncode,result.stdout)
with concurrent.futures.ThreadPoolExecutor(max_workers=args.jobs) as executor:
    results=list(executor.map(compile_one,enumerate(sources)))
failed=[x for x in results if x[2]]
if failed:
    for o,f,rc,out in failed: print("ERROR",f.name,"\n",out[-8000:])
    raise SystemExit(str(len(failed))+" compilation errors")
frameworks=["Foundation","UIKit","CoreGraphics","CoreFoundation","CoreLocation","CFNetwork","AssetsLibrary","MobileCoreServices","AVFoundation","AudioToolbox","CoreMedia","QuartzCore","SystemConfiguration","Security","MediaPlayer"]
link=[compiler,"-target","armv7-apple-ios8.0","-isysroot",str(args.sdk)]
for f in frameworks: link+=["-framework",f]
link += [str(x[0]) for x in results] + ["-lz","-o",str(app/"Minstrel")]
r=subprocess.run(link,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
(build/"link.log").write_text(r.stdout)
if r.returncode: print(r.stdout[-10000:]); raise SystemExit("Link failed")
subprocess.run([str(args.signer),"-S","-Hsha1",str(app/"Minstrel")],check=True)
ipa=build/("Minstrel-smoke.ipa" if args.smoke_test else "Minstrel.ipa")
with zipfile.ZipFile(ipa,"w",compression=zipfile.ZIP_DEFLATED) as z:
    for f in app.rglob("*"):
        if f.is_file(): z.write(f,f.relative_to(stage))
print("IPA:",ipa,"bytes:",ipa.stat().st_size)
