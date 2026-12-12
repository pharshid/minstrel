#!/usr/bin/env python3
"""Adapt only the staged DTCoreText 1.6.27 sources for the classic iOS 6.1 build.

DTFoundation 1.7.5 selects its existing iOS 6 paths using the deployment target.
The newer SDK alone would opt DTCoreText into TextKit and NSURLSession.
"""
from pathlib import Path
import sys


def patch(inc):
    core = inc / "DTCoreText"
    if (inc.name != "include" or inc.parent.name != "src" or inc.parent.parent.name != "stage"
            or inc.is_symlink() or core.is_symlink() or not (inc / "DTFoundation/DTLog.m").is_file()):
        raise SystemExit("Expected the build's stage/src/include directory")
    sources = {}

    def replace(name, old, new):
        path = core / name
        if path.is_symlink() or not path.is_file():
            raise SystemExit(f"Missing staged dependency file: {path}")
        if path not in sources:
            sources[path] = path.read_text(encoding="utf-8")
        text = sources[path]
        if text.count(old) != 1:
            raise SystemExit(f"Unexpected DTCoreText 1.6.27 source in {name}: {old[:64]!r}")
        sources[path] = text.replace(old, new)

    # Keep DT's own attachment metrics, image renderer and NSCoding methods.
    # TextKit's NSTextAttachment superclass and attribute constant start in 7.
    # Use the same pre-7 key as DTCoreTextConstants.m and the application.
    replace("DTCompatibility.h", "#import <UIKit/UIKit.h>", """#import <UIKit/UIKit.h>
#if !RB_IOS6
#error Classic DTCoreText sources must be staged separately for RB_IOS6
#endif
#ifndef NSAttachmentAttributeName
#define NSAttachmentAttributeName @"NSAttachmentAttributeName"
#endif""")
    replace("DTTextAttachment.h", "@interface DTTextAttachment : NSTextAttachment",
            "@interface DTTextAttachment : NSObject <NSCoding>")
    # Select the existing NSURLConnection code and the pre-TextKit paragraph
    # bridge. DT's native CTTextTab and run delegate paths remain available.
    replace("DTCompatibility.h", "#if __IPHONE_OS_VERSION_MAX_ALLOWED >= __IPHONE_9_0",
            "#if !RB_IOS6 && __IPHONE_OS_VERSION_MAX_ALLOWED >= __IPHONE_9_0")
    replace("DTCompatibility.h", "#if __IPHONE_OS_VERSION_MAX_ALLOWED > __IPHONE_6_1\n"
            "\t\t#define DTCORETEXT_SUPPORT_NSPARAGRAPHSTYLE_TABS 1",
            "#if !RB_IOS6 && __IPHONE_OS_VERSION_MAX_ALLOWED > __IPHONE_6_1\n"
            "\t\t#define DTCORETEXT_SUPPORT_NSPARAGRAPHSTYLE_TABS 1")
    replace("DTCoreTextLayoutFrame.m", "[self.lines firstObject]",
            "self.lines.count ? [self.lines objectAtIndex:0] : nil")
    # DT's own superscript/subscript offsets above this block work on iOS 6.
    replace("DTCoreTextLayoutFrame.m",
            "if (DTCoreTextModernAttributesPossible())\n"
            "\t\t\t{\n"
            "\t\t\t\tNSNumber *baselineOffset = oneRun.attributes[NSBaselineOffsetAttributeName];\n"
            "\t\t\t\tif (baselineOffset)\n"
            "\t\t\t\t{\n"
            "\t\t\t\t\ttextPosition.y += [baselineOffset floatValue];\n"
            "\t\t\t\t}\n"
            "\t\t\t}", "// No TextKit baseline attribute on iOS 6.")
    replace("DTHTMLElement.m", """    #if DTCORETEXT_SUPPORT_NS_ATTRIBUTES
        if (___useiOS6Attributes)
            {
            [tmpDict setObject:_underlineColor forKey:NSUnderlineColorAttributeName];
            }
        else
    #endif
            {
            [tmpDict setObject:_underlineColor.CGColor forKey:(id)kCTUnderlineColorAttributeName];
            }""", "        [tmpDict setObject:(__bridge id)_underlineColor.CGColor "
                 "forKey:(__bridge id)kCTUnderlineColorAttributeName];")
    # These are complete references. Preserve their URL delimiters, including
    # the scheme and directory separators, while escaping non-ASCII text.
    replace("DTImageTextAttachment.m",
            "[src stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]]",
            "[src stringByAddingPercentEscapesUsingEncoding:NSUTF8StringEncoding]")
    replace("NSString+HTML.m",
            "[self stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet ASCIICharacterSet]]",
            "[self stringByAddingPercentEscapesUsingEncoding:NSUTF8StringEncoding]")
    # NSScanner's unsigned decimal method arrived in 7. A signed 64-bit scan
    # covers every Unicode scalar. Invalid references use the literal fallback.
    for scan in ("scanHexLongLong", "scanUnsignedLongLong"):
        decimal = scan == "scanUnsignedLongLong"
        method = "scanLongLong" if decimal else scan
        replace("NSString+HTML.m",
                "unsigned long long scannedLongLong;\n\t\t\t\t\n"
                f"\t\t\t\tif ([scanner {scan}:&scannedLongLong] && scannedLongLong <= UINT32_MAX &&",
                ("" if decimal else "unsigned ") + "long long scannedLongLong;\n"
                f"\t\t\t\tif ([scanner {method}:&scannedLongLong] && scannedLongLong > 0 && "
                "scannedLongLong <= 0x10ffff && (scannedLongLong < 0xd800 || scannedLongLong > 0xdfff) &&")

    # Check every source match before writing anything, even with python -O.
    for path, text in sources.items():
        path.write_text(text, encoding="utf-8")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("Usage: classic-dependencies.py STAGE/src/include")
    patch(Path(sys.argv[1]).resolve())
