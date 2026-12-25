#!/usr/bin/env python3
"""Build a separate, zero-JavaScript ARMv7 DTCoreText experiment."""
from pathlib import Path
import subprocess as sp
import shutil
import sys
import plistlib
import zipfile
import concurrent.futures
import argparse
import hashlib

parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument("--build",type=Path,default=Path.home()/"tools/minstrel-ios8-build/audit/full-native/prototype")
parser.add_argument("--refs",type=Path,default=Path.home()/"tools/minstrel-ios8-build/audit/full-native")
parser.add_argument("--toolchain",type=Path,default=Path.home()/"tools/ipad-reader-build/toolchain/linux/iphone")
parser.add_argument("--sdk",type=Path,default=Path.home()/"tools/ipad-reader-build/sdk/iPhoneOS10.3.sdk")
parser.add_argument("--signer",type=Path,default=Path.home()/"tools/ipad-reader-build/ldid")
targets=parser.add_mutually_exclusive_group()
targets.add_argument("--ios6",dest="ios6",action="store_true",help="build the default iOS 6.1 ARMv7 reader")
targets.add_argument("--ios8",dest="ios6",action="store_false",help="build the optional iOS 8 reader")
parser.set_defaults(ios6=True)
parser.add_argument("--validation-bundle",action="store_true",help="package an isolated test app; never replaces the ordinary reader")
parser.add_argument("--local-keychain",action="store_true",help="opt in to the app-only local Keychain identity for the existing jailbroken iOS 6 test device; not Apple provisioning")
a=parser.parse_args()
if a.local_keychain and not a.ios6:parser.error("--local-keychain is limited to the iOS 6 device")
minimum_os="6.1" if a.ios6 else "8.0"
target="armv7-apple-ios"+minimum_os
here=Path(__file__).resolve().parent
repo=here.parents[2]
build=a.build.resolve()
build.mkdir(parents=True,exist_ok=True)
refs=a.refs.resolve()
libs=[("DTCoreText","1.6.27","https://github.com/Cocoanetics/DTCoreText.git","9d2d4d2296e5d2d852a7d3c592b817d913a5d020"),("DTFoundation","1.7.5","https://github.com/Cocoanetics/DTFoundation.git","988a96d96e2136eecdfdf0b308f8d4cd7a748cf9")]
for name,tag,url,revision in libs:
    path=refs/(name+"-"+tag)
    if not path.exists():
        sp.run(["git","clone","--depth","1","--branch",tag,url,str(path)],check=True)
    actual=sp.check_output(["git","-C",str(path),"rev-parse","HEAD"],text=True).strip()
    if actual!=revision:raise SystemExit("Unexpected revision "+actual)
    if sp.check_output(["git","-C",str(path),"status","--porcelain"],text=True).strip():
        raise SystemExit("Reference checkout is modified: "+str(path))
dt=refs/"DTCoreText-1.6.27/Core/Source"
foundation=refs/"DTFoundation-1.7.5/Core/Source"
stage=build/"stage"
if stage.exists():shutil.rmtree(stage)
src=stage/"src";src.mkdir(parents=True)
app=stage/"Payload/NativeText.app";app.mkdir(parents=True)
objects=stage/"objects";objects.mkdir()
inc=src/"include"
for key in ("DTCoreText","DTFoundation"):
    (inc/key).mkdir(parents=True)
# Copy only relevant DTFoundation subspecs, deliberately exclude its WebView category.
foundation_dirs=[foundation,foundation/"iOS",foundation/"DTHTMLParser",foundation/"iOS/DTAnimatedGIF"]
sources=[]
for directory in foundation_dirs:
    for file in sorted(directory.glob("*")):
        if file.suffix not in (".h",".m") or "UIWebView" in file.name:continue
        dst=inc/"DTFoundation"/file.name
        shutil.copy2(file,dst)
        if file.suffix==".m":sources.append(dst)
for file in sorted(dt.glob("*")):
    if file.suffix not in (".h",".m",".c"):continue
    dst=inc/"DTCoreText"/file.name
    shutil.copy2(file,dst)
    if file.suffix in (".m",".c"):sources.append(dst)
# DTCoreText 1.6.27 still contains a redundant iOS 11 safe-area hook.
# Remove it only from the staged copy; no pre-iOS-11 behavior changes.
f=inc/"DTCoreText/DTAttributedTextView.m"
s=f.read_text()
old="- (void)safeAreaInsetsDidChange\n{\n\t[super safeAreaInsetsDidChange];\n}"
assert s.count(old)==1
s=s.replace(old,"")
old="if (CGRectEqualToRect(contentFrame, self.attributedTextContentView.frame))"
assert s.count(old)==1
s=s.replace(old,"if (!CGRectEqualToRect(contentFrame, self.attributedTextContentView.frame))")
# UIScrollView already reserves the reading margins in both contentFrame and
# contentOffset. The pinned DT view copied the same insets into its layouter,
# doubling horizontal margins and shrinking the line width a second time.
old="self.attributedTextContentView.edgeInsets = self.contentInset;"
assert s.count(old)==1
f.write_text(s.replace(old,"self.attributedTextContentView.edgeInsets = UIEdgeInsetsZero;"))
# CoreText's optional direct pointers are NULL for some iOS 8 glyph runs.
# The pinned DTCoreText implementation dereferenced the NULL string index
# pointer in physical tap testing. Use the documented copying APIs in both
# hit-test geometry and indices. Keep the upstream checkout pristine.
f=inc/"DTCoreText/DTCoreTextGlyphRun.m"
s=f.read_text()
start=s.index("- (CGRect)frameOfGlyphAtIndex:(NSInteger)index\n{")
end=s.index("// bounds of an image encompassing the entire run",start)
s=s[:start]+"""- (CGRect)frameOfGlyphAtIndex:(NSInteger)index
{
    if (!_run || !_line || index < 0 || index >= self.numberOfGlyphs) return CGRectNull;
    if (!_didCalculateMetrics) [self calculateMetrics];
    CGPoint position = CGPointZero;
    CGSize advance = CGSizeZero;
    CTRunGetPositions(_run, CFRangeMake(index,1), &position);
    CTRunGetAdvances(_run, CFRangeMake(index,1), &advance);
    CGFloat x = _line.baselineOrigin.x + position.x;
    CGFloat width = advance.width;
    if (width < 0) { x += width; width = -width; }
    CGRect rect = CGRectMake(x, _line.baselineOrigin.y - _ascent - position.y,
                             width, _ascent + _descent);
    return rect;
}
- (NSArray *)stringIndices
{
    if (!_stringIndices)
    {
        NSInteger count = _run ? self.numberOfGlyphs : 0;
        NSMutableArray *array = [NSMutableArray arrayWithCapacity:MAX(0,count)];
        for (NSInteger i=0; i<count; i++)
        {
            CFIndex index = kCFNotFound;
            CTRunGetStringIndices(_run, CFRangeMake(i,1), &index);
            if (index >= 0) index += _line.stringLocationOffset;
            [array addObject:@(index)];
        }
        _stringIndices = array;
    }
    return _stringIndices;
}

"""+s[end:]
f.write_text(s)
f=inc/"DTCoreText/DTCoreTextLayoutLine.m"
s=f.read_text()
old="CTRunRef oneRun = CFArrayGetValueAtIndex(runs, i);"
assert s.count(old)==1
s=s.replace(old,old+"\n                if (!oneRun || CTRunGetGlyphCount(oneRun)<=0) continue;")
old="CGPoint *positionsBuffer = malloc(positionsBufferSize);"
assert s.count(old)==1
s=s.replace(old,old+"\n                    if (!positionsBuffer) continue;")
f.write_text(s)
# Bound dependency thumbnail caching across chapters, in the staged copy only.
f=inc/"DTCoreText/DTImageTextAttachment.m"
s=f.read_text()
old="imageCache = [[NSCache alloc] init];"
assert s.count(old)==1
s=s.replace(old,old+" imageCache.totalCostLimit=12*1024*1024; imageCache.countLimit=48;")
for member in ("contentURL","_contentURL"):
    old="[[DTImageTextAttachment sharedImageCache] setObject:image forKey:["+member+" absoluteString]];"
    new="[[DTImageTextAttachment sharedImageCache] setObject:image forKey:["+member+" absoluteString] cost:(NSUInteger)(image.size.width*image.size.height*image.scale*image.scale*4)];"
    assert s.count(old)==1
    s=s.replace(old,new)
f.write_text(s)
# Keep the synthetic small-caps source alongside the visual glyph string.
# Each transformed run has unique provenance, preventing adjacent identical
# runs from being merged into one ambiguous source range.
f=inc/"DTCoreText/NSAttributedString+SmallCaps.m"
s=f.read_text()
old="\t\t\tpart = [part uppercaseString];\n\t\t\tNSAttributedString *partString = [[NSAttributedString alloc] initWithString:part attributes:smallAttributes];"
new="""            NSString *sourcePart=part;
            part=[part uppercaseString];
            NSMutableDictionary *runAttributes=[smallAttributes mutableCopy];
            runAttributes[@"RBSourceSmallCaps"]=@{@"source":sourcePart,@"run":[NSUUID UUID].UUIDString};
            NSAttributedString *partString=[[NSAttributedString alloc] initWithString:part attributes:runAttributes];"""
assert s.count(old)==1
f.write_text(s.replace(old,new))
# All font variants must honor the same whitespace policy as ordinary text.
f=inc/"DTCoreText/DTTextHTMLElement.m"
s=f.read_text()
assert s.count("initWithString:_text attributes:smallAttributes")==1
assert s.count("synthesizedSmallCapsAttributedStringWithText:_text attributes:attributes")==1
f.write_text(s.replace("initWithString:_text attributes:smallAttributes","initWithString:text attributes:smallAttributes").replace("synthesizedSmallCapsAttributedStringWithText:_text attributes:attributes","synthesizedSmallCapsAttributedStringWithText:text attributes:attributes"))
# Existing indexed archive service and vetted MiniZip subset.
mini=repo/"cordova/src_plugins/readbeyond-plugin-unzipper/src/ios/MiniZip"
for file in mini.glob("*.h"):shutil.copy2(file,src/file.name)
for name in ("ioapi.c","unzip.c"):
    dst=src/name;shutil.copy2(mini/name,dst);sources.append(dst)
for file in (here.parent/"native").glob("RBArchiveService.*"):
    dst=src/file.name;shutil.copy2(file,dst)
    if file.suffix==".m":sources.append(dst)
if a.ios6:
    sp.run([sys.executable,"-B",here/"classic-dependencies.py",inc],check=True)
for file in sorted(here.glob("*")):
    if file.suffix not in (".m",".h",".c"):continue
    if a.ios6 and file.name=="RBScheduledPlaybackBackend.m":continue
    if not a.validation_bundle and file.name in ("RBValidationMailbox.m","RBValidationBackground.m"):continue
    if not a.ios6 and file.suffix==".m" and file.name.startswith("RBClassic"):continue
    dst=src/file.name;shutil.copy2(file,dst)
    if file.suffix in (".m",".c"):sources.append(dst)
shutil.copy2(dt/"default.css",app/"default.css")
sp.run([sys.executable,"-B",here/"tests/prepare-user-guide.py",here/"USER-GUIDE.md",app/"UserGuide.plist"],check=True)
for name,tag,_,_ in libs:
    root=refs/(name+"-"+tag)
    license=next((x for x in root.iterdir() if x.name.upper().startswith("LICENSE") and x.is_file()),None)
    if license:shutil.copy2(license,app/(name+"-LICENSE.txt"))
shutil.copy2(repo/"LICENSE",app/"Minstrel-LICENSE.txt")
# Pinned upstream Libron v0.33 standard TTF release (not the Kobo variant).
libron_hashes={
    "Libron-Bold.ttf":"fd1957eccbe5b50f602f519ed93d04a87a3cd99ecf3e7b0457a4b9af918207d5",
    "Libron-BoldItalic.ttf":"aacd1b2374821024648e5c64407854f3ce31e7262c6256052337518e32c685d5",
    "Libron-Italic.ttf":"3ab2504b303a7b1ef27d1b5e259a5475c931375e937af998029698ffeb85fd30",
    "Libron-Regular.ttf":"c703edbea33560ed2fe0f8bd494b5d15864791cede7063498b1258e7bfc96d28",
    "OFL.txt":"bc596e272be47691f70c090bca17a8b6e58bd021baada8be18510beceed6cfbd"}
# Tabler Icons v3.62.0. RBIconPaths.h is generated from icons/tabler.
sp.run([sys.executable,"-B",here/"icons/make-icons.py","--check"],check=True)
tabler_license=here/"icons/tabler/LICENSE"
if hashlib.sha256(tabler_license.read_bytes()).hexdigest()!="b740a1d46122672da62833e97f7e7c8a13fa85cbc7445b584b297cc00dde93db":raise SystemExit("Unexpected Tabler license")
shutil.copy2(tabler_license,app/"Tabler-Icons-LICENSE.txt")
for filename,digest in sorted(libron_hashes.items()):
    asset=here/"fonts/libron"/filename
    if hashlib.sha256(asset.read_bytes()).hexdigest()!=digest:
        raise SystemExit("Unexpected Libron asset: "+filename)
    shutil.copy2(asset,app/("Libron-OFL.txt" if filename=="OFL.txt" else filename))
# Match the existing build's compatibility shim for missing trimmed-SDK symbols.
sp.run([sys.executable,'-B',here/'tests/prepare-localization.py',here,app/'TranslationTemplate.pot','--stage',src],check=True)
compat=src/"LegacyCCompat.c"
compat.write_text("""
#include <stddef.h>
#undef memcpy
__attribute__((visibility("hidden"))) void *memcpy(void *dst,const void *src,size_t n) {
    volatile unsigned char *d=dst; const volatile unsigned char *s=src;
    while(n--) *d++=*s++;
    return dst;
}
void *minstrel_memcpy(void *dst,const void *src,size_t n) { return memcpy(dst,src,n); }
int minstrel_strcmp(const char *a,const char *b) {
    while(*a && *a==*b) { ++a; ++b; }
    return (unsigned char)*a-(unsigned char)*b;
}
#undef strcmp
#define HIDDEN __attribute__((visibility("hidden")))
HIDDEN int strcmp(const char *a,const char *b){return minstrel_strcmp(a,b);}
HIDDEN int strncmp(const char *a,const char *b,size_t n){
    for(size_t i=0;i<n;i++){
        unsigned char x=a[i],y=b[i];
        if(!x||x!=y)return (int)x-(int)y;
    }
    return 0;
}
HIDDEN char *strchr(const char *s,int c){
    do{if((unsigned char)*s==(unsigned char)c)return (char *)s;}while(*s++);
    return NULL;
}
HIDDEN void *memchr(const void *src,int c,size_t n){
    const unsigned char *p=src;
    while(n--){if(*p==(unsigned char)c)return (void *)p;p++;}
    return NULL;
}
HIDDEN int memcmp(const void *a,const void *b,size_t n){
    const unsigned char *x=a,*y=b;
    for(size_t i=0;i<n;i++)if(x[i]!=y[i])return (int)x[i]-(int)y[i];
    return 0;
}
HIDDEN void *memset(void *dst,int c,size_t n){
    volatile unsigned char *d=dst;
    while(n--)*d++=(unsigned char)c;
    return dst;
}
""")
sources.append(compat)
a.sdk = a.sdk.resolve()
cc=str(a.toolchain.resolve()/"bin/clang")
base=[cc,"-target",target,"-isysroot",str(a.sdk),"-O2","-fblocks","-Isrc","-Isrc/include","-Isrc/include/DTCoreText","-Isrc/include/DTFoundation","-I"+str(a.sdk/"usr/include/libxml2"),"-Wno-deprecated-declarations","-Wno-nullability-completeness","-Wno-incompatible-pointer-types","-Wno-unguarded-availability"]
if a.ios6:
    base+=["-DRB_IOS6=1","-Werror=unguarded-availability"]
def compile_one(item):
    i,f=item
    o=objects/(str(i)+"-"+f.stem+".o")
    command=base.copy()
    if f.suffix==".m":
        if a.validation_bundle and f.parent==src:command.append("-DRB_VALIDATION_MAILBOX=1")
        command+=["-fobjc-arc","-include","UIKit/UIKit.h","-include","CoreText/CoreText.h"]
        if a.ios6 and f.parent==src and f.name!="RBClassicFoundation.m":
            for header in ("RBClassicFoundation.h","RBClassicText.h","RBClassicAlert.h","RBClassicSession.h"):
                command+=["-include","src/"+header]
    else:command+=["-fno-builtin","-Dmemcpy=minstrel_memcpy","-Dstrcmp=minstrel_strcmp"]
    r=sp.run(command+["-c",str(f.relative_to(stage)),"-o",str(o.relative_to(stage))],cwd=stage,stdout=sp.PIPE,stderr=sp.STDOUT,text=True)
    (objects/(str(i)+"-"+f.stem+".log")).write_text(r.stdout)
    return o,f,r
print("Compiling",len(sources),"native source files",flush=True)
with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
    results=list(pool.map(compile_one,enumerate(sources)))
failed=[x for x in results if x[2].returncode]
if failed:
    for o,f,r in failed:print("ERROR",f.name,r.stdout[-1800:])
    raise SystemExit(str(len(failed))+" compilation failures")
# ld64-609 crashes deduplicating some ARMv7 code in the parser.
link=[cc,"-target",target,"-isysroot",str(a.sdk),"-Wl,-no_deduplicate"]
if a.ios6:
    # Apple's iOS 10 SDK assigns URL loading symbols to CFNetwork. On iOS
    # 6.1 the Objective-C surface is exported by Foundation. Provide the
    # correct two-level bindings without changing the caller's SDK.
    framework=Path("Foundation.framework/Foundation.tbd")
    stub=(a.sdk/"System/Library/Frameworks"/framework).read_text()
    for section, names in (
        ("symbols:", "_NSURLAuthenticationMethodServerTrust"),
        ("objc-classes:", "_NSHTTPURLResponse, _NSMutableURLRequest, _NSURLCache, _NSURLConnection, _NSURLCredential, _NSURLRequest"),
    ):
        marker=stub.index("[",stub.index(section,stub.index("exports:")))+1
        stub=stub[:marker]+" "+names+","+stub[marker:]
    shim=stage/"classic-frameworks"/framework
    shim.parent.mkdir(parents=True,exist_ok=True)
    shim.write_text(stub)
    link.append("-Fclassic-frameworks")
for framework in ("Foundation","UIKit","CoreGraphics","CoreFoundation","CoreText","ImageIO","QuartzCore","AVFoundation","MediaPlayer","AudioToolbox","CoreMedia","MobileCoreServices","SystemConfiguration","Security","CFNetwork"):
    if a.ios6 and framework=="CFNetwork":continue
    link+=["-framework",framework]
# In the classic target multiple categories extend Foundation classes.
# ld64-609 can emit their method lists in different orders across identical
# links. Preserve the individual lists for the Objective-C runtime.
if a.ios6:link.append("-Wl,-no_objc_category_merging")
# Keep the input order fixed even when legacy ld64 needs another attempt.
link += sorted((str(x[0].relative_to(stage)) for x in results), reverse=True)
link += ["-lxml2","-lz","-lsqlite3","-o",str((app/"NativeText").relative_to(stage))]
for attempt in range(3):
    r=sp.run(link,cwd=stage,stdout=sp.PIPE,stderr=sp.STDOUT,text=True)
    (build/("link.log" if attempt == 0 else f"link-retry-{attempt}.log")).write_text(r.stdout)
    if r.returncode == 0 or "Segmentation fault" not in r.stdout:
        break
if r.returncode:print(r.stdout[-10000:]);raise SystemExit("Link failed")
info={"CFBundleExecutable":"NativeText","CFBundleIdentifier":"local.dev.minstreltext","CFBundleName":"MinstrelText","CFBundleDisplayName":"Minstrel Text","CFBundleVersion":"41","CFBundleShortVersionString":"0.39.1","CFBundlePackageType":"APPL","MinimumOSVersion":minimum_os,"UIDeviceFamily":[2],"UIFileSharingEnabled":True,"UIBackgroundModes":["audio"],"UISupportedInterfaceOrientations":["UIInterfaceOrientationPortrait","UIInterfaceOrientationPortraitUpsideDown","UIInterfaceOrientationLandscapeLeft","UIInterfaceOrientationLandscapeRight"]}
info["UIAppFonts"]=sorted(n for n in libron_hashes if n.endswith(".ttf"))
if a.validation_bundle:
    info["CFBundleURLTypes"]=[{"CFBundleURLName":"local.dev.minstreltext.validation.return",
                               "CFBundleURLSchemes":["minstrel371-checks"]}]
    shutil.copy2(here/"tests/minstrel-suites.json",app/"MinstrelSuites.json")
    sp.run([sys.executable,"-B",here/"tests/make-reliability-fixtures.py",app/"R1"],check=True)
    sp.run([sys.executable,"-B",here/"tests/make-gap-fixture.py",app/"Gaps/Minstrel-gaps.epub"],check=True)
    info.update(CFBundleIdentifier="local.dev.minstreltext.validation",CFBundleName="MinstrelValidation",CFBundleDisplayName="Minstrel Checks")
# Reuse the project's original opaque iPad artwork for Home, Spotlight and Settings.
icon_names=("icon-small","icon-40","icon-76")
for icon_name in icon_names:
    for scale in ("","@2x"):
        filename=icon_name+scale+".png"
        shutil.copy2(repo/"graphics/icon/ios"/filename,app/filename)
primary_icon={"CFBundleIconFiles":list(icon_names),"UIPrerenderedIcon":True}
info["CFBundleIcons"]={"CFBundlePrimaryIcon":primary_icon}
info["CFBundleIcons~ipad"]={"CFBundlePrimaryIcon":primary_icon}
(app/"Info.plist").write_bytes(plistlib.dumps(info))
def write_ipa(ipa):
    with zipfile.ZipFile(ipa, "w") as archive:
        for path in sorted(app.rglob("*")):
            if path.is_file():
                entry = zipfile.ZipInfo(path.relative_to(stage).as_posix())  # ZIP epoch
                entry.create_system = 3  # Unix file modes
                mode = 0o100755 if path == app/"NativeText" else 0o100644
                entry.external_attr = mode << 16
                archive.writestr(entry, path.read_bytes(), zipfile.ZIP_DEFLATED)

write_ipa(build/"MinstrelText-unsigned.ipa")
sign_option="-S"
if a.local_keychain:
    from local_keychain_identity import local_keychain_entitlements
    entitlements=local_keychain_entitlements(info["CFBundleIdentifier"])
    entitlements_path=build/"MinstrelText-local-entitlements.plist"
    entitlements_path.write_bytes(plistlib.dumps(entitlements))
    sign_option="-S"+str(entitlements_path)
sp.run([str(a.signer),sign_option,"-Hsha1",str(app/"NativeText")],check=True)
if a.local_keychain:
    actual=plistlib.loads(sp.check_output([str(a.signer),"-e",str(app/"NativeText")]))
    if actual!=entitlements:raise SystemExit("Local app entitlements did not verify")
ipa=build/"MinstrelText.ipa"
write_ipa(ipa)
print("IPA:",ipa,ipa.stat().st_size,"bytes")
