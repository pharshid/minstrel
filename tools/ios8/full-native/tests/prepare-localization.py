#!/usr/bin/env python3
"""Extract a deterministic gettext template and bind fixed labels in the build stage."""
import argparse
import ast
from pathlib import Path
import json
import plistlib
import re
import runpy

HERE = Path(__file__).resolve().parent
# Restrict automatic rewrites to reviewed UIKit files. Every other source
# opts in explicitly with RBL and RBLPlural. The checkout is always read-only.
SCREENS = set("""
main RBABZController RBAnnotationUI RBAudiobooks RBCaptionsView RBComics
RBLibraryController RBOPDSController RBPlaybackControls RBReadingUI RBPersonalBackup
RBRenderedFind RBStorytellerLogin RBStorytellerReader
""".split())
TOKENS = re.compile(r'''//[^\n]*|/\*.*?\*/|@?"(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*' ''', re.S | re.X)
LITERAL = r"@<\d+>"
KEY = r"(?:(?:@<\d+>)\s*)+"
TARGET = r"\b[A-Za-z_]\w*(?:\.[A-Za-z_]\w*)*"
PROPERTY = re.compile(
    rf"(?<![\w.>])({TARGET})\.(text|title|placeholder|prompt|accessibilityLabel|accessibilityHint|accessibilityValue)"
    rf"\s*=\s*(?:({LITERAL})|RBL\(\s*({LITERAL})\s*\))\s*;")
BUTTON = re.compile(rf"\[({TARGET}) setTitle:\s*({LITERAL})\s+forState:\s*UIControlStateNormal\];")
CREATE = re.compile(rf"\[self button:(nil|{LITERAL})(?: label:({LITERAL}))? action:@selector\(\w+\)\]")
# These controls update their text repeatedly. Match specific display-only
# expressions and leave untouched all protocol fields and asset identifiers.
PLAYBACK_TEXT = re.compile(
    r'(?:self\.(?:playButton|followButton)\.accessibility(?:Label|Value)='
    r'|NSString \*title=self\.following\?|NSString \*timerValue=|title=|timerValue='
    r'|return section==0\?|return \[NSString stringWithFormat:)[^;\n]+')
STYLE = re.compile(rf"\bRBStyleActionButton\(\s*({TARGET})\s*,\s*(nil|{LITERAL})\s*,\s*(nil|{LITERAL})\s*,\s*({LITERAL})\s*\)")
SELECTOR = re.compile(rf"\b(actionWithTitle|alertControllerWithTitle|initWithTitle|presentSelection|button|label|showMessage|setMessage|message):\s*({LITERAL})(?=[\s\]])")
FORMAT = re.compile(rf"(\.(?:text|accessibilityLabel|accessibilityHint|accessibilityValue|prompt)\s*=\s*\[NSString stringWithFormat:)\s*({LITERAL})\s*,")
SEGMENTS = re.compile(rf"(initWithItems:\s*@\[)({LITERAL}(?:\s*,\s*{LITERAL})+)(\])")
END_UI = {
    "main": "- (void)tick:(NSTimer *)timer {",
    "RBOPDSController": "@implementation RBOPDSCancelledPublication",
    "RBAnnotationUI": "static void RBNoteValidationTap(",
    "RBStorytellerLogin": "NSDictionary *RBStorytellerLoginNativeValidation(",
}


def convert(name, text, entries):
    tokens = []

    def store(match):
        index = len(tokens)
        tokens.append(match[0])
        return ("@" if match[0].startswith('@"') else "~") + f"<{index}>"

    def restore(match):
        return tokens[int(match[0][2:-1])]

    def value(token):
        return "".join(ast.literal_eval(tokens[int(t[2:-1])][1:])
                       for t in re.findall(LITERAL, token))

    def remember(key, plural=None):
        if not key:
            raise ValueError(f"{name}: empty translation key")
        if key in entries and entries[key] != plural:
            raise ValueError(f"{name}: inconsistent plural for {key}")
        entries[key] = plural

    def label(token):
        key = value(token)
        if (not any(c.isalpha() for c in key) or "://" in key or
                re.search(r"\b(?:fixture|fixtures|verification|validation|diagnostic|tests?)\b", key, re.I)):
            return token
        remember(key)
        return "RBL(" + token + ")"

    def property_set(match):
        target, field, token, explicit = match.groups()
        # Avoid model fields, editing buffers, and model-supplied captions.
        if field == "title" and target != "self":
            return match[0]
        if field == "text" and any(k in target.lower() for k in ("editor","textview","input","field")):
            return match[0]
        if field == "prompt" and not target.endswith("navigationItem"):
            return match[0]
        key = token or explicit
        if not explicit and label(key) == key:
            return match[0]
        return f'RBLSet({target},@"{field}",{key});'

    def button_set(match):
        if label(match[2]) == match[2]:
            return match[0]
        return f'RBLSet({match[1]},@"normalTitle",{match[2]});'

    def style(match):
        for token in match.groups()[2:]:
            if token != "nil":
                remember(value(token))
        return match[0].replace("RBStyleActionButton", "RBLStyleActionButton", 1)

    def menu(match):
        return match[1] + re.sub(LITERAL, lambda m: label(m[0]), match[2])

    code = TOKENS.sub(store, text)
    # Work with tokens instead of regex over raw strings. Comments, escaped
    # quotes, C data, menu IDs, SQL and localization keys stay untouched.
    for match in re.finditer(rf"\bRBL\(\s*({KEY})\)", code):
        remember(value(match[1]))
    for match in re.finditer(rf"\bRBLPlural\(\s*({KEY}),\s*({KEY}),", code):
        remember(value(match[1]), value(match[2]))
    if name not in SCREENS:
        return text
    end = code.find(END_UI[name]) if name in END_UI else -1
    if end < 0:
        end = len(code)
    body = code[:end]
    # Bound dictionaries to the actual reader menu. Fields named "title"
    # elsewhere may contain book data or a test protocol value.
    if name == "main":
        start = body.find("- (void)showMore {")
        finish = body.find("[self presentSelection:", start)
        if start >= 0 and finish > start:
            def menu_label(m):
                if value(m[1].split(":")[0]) not in ("title", "detail"):
                    return m[0]
                prefix, marker, literals = m[2].rpartition("?")
                return m[1]+prefix+marker+re.sub(LITERAL, lambda token: label(token[0]), literals)
            actions = re.sub(rf"({LITERAL}\s*:\s*)((?:[^,\n{{}}]+?\?)?{LITERAL}(?:\s*:\s*{LITERAL})?)",
                             menu_label, body[start:finish])
            body = body[:start] + actions + body[finish:]
    body = PROPERTY.sub(property_set, body)
    body = BUTTON.sub(button_set, body)
    body = STYLE.sub(style, body)
    if name in {"main", "RBPlaybackControls"}:
        def track_button(m):
            # The selector pass translates the two initializer arguments.
            # Retain their English keys separately for live changes.
            title, hint = m[1], m[2] or "nil"
            if title != "nil" and label(title) == title:
                title = "nil"
            if title == hint == "nil":
                return m[0]
            return f"RBLTrackButton({m[0]},{title},{hint})"
        body = CREATE.sub(track_button, body)
    body = SELECTOR.sub(lambda m: m[1]+":"+label(m[2]), body)
    body = SEGMENTS.sub(lambda m: menu(m)+m[3], body)
    if name == "RBPlaybackControls":
        # These are labels in the time and toggle controls, never book data.
        def playback(m):
            def localize(t):
                if m[0][:t.start()].endswith("RBL(") or value(t[0]) in ("%lu:%02lu:%02lu", "%lu:%02lu"):
                    return t[0]
                return label(t[0])
            return re.sub(LITERAL, localize, m[0])
        body = PLAYBACK_TEXT.sub(playback, body)
        body = re.sub(rf'(\bbutton,nil,i\?{LITERAL}:{LITERAL},i\?)({LITERAL}):({LITERAL})',
                      lambda m: m[1]+label(m[2])+":"+label(m[3]), body)
        body = re.sub(rf'(rewind\?\[NSString stringWithFormat:)({LITERAL})(,rewind\]:)({LITERAL})',
                      lambda m: m[1]+label(m[2])+m[3]+label(m[4]), body)
    if name == "RBLibraryController":
        # A book count is a complete localized phrase, while the reuse
        # identifier "book" and sort mode names must retain their bytes.
        def books(m):
            if tuple(map(value, m.groups())) != ("%lu %@", "book", "books"):
                return m[0]
            remember("%@ book", "%@ books")
            return ('[NSString stringWithFormat:RBLPlural(@"%@ book",@"%@ books",self.records.count),'
                    'RBLNumber(@(self.records.count))]')
        body = re.sub(rf'\[NSString stringWithFormat:({LITERAL}),\(unsigned long\)self\.records\.count,'
                      rf'self\.records\.count==1\?({LITERAL}):({LITERAL})\]', books, body)
        body = re.sub(rf'(self\.accessibilityHint=RBLibraryRejected\(book\)\?|'
                      rf'\[book\[{LITERAL}\] integerValue\]==RBPackageNeedsInspection\?|'
                      rf'status==RBPackage(?:Unsupported|Corrupt)\?)({LITERAL})(?::({LITERAL}))?',
                      lambda m: m[1]+label(m[2])+(":"+label(m[3]) if m[3] else ""), body)
        def untitled(m):
            if (value(m[1]), value(m[2])) != ("title", "Untitled book"):
                return m[0]
            return f"book[{m[1]}]?:" + label(m[2])
        body = re.sub(rf'book\[({LITERAL})\]\?:({LITERAL})', untitled, body)
    if name == "RBReadingUI":
        # The controls display human-readable labels and use a parallel,
        # untranslated values array to persist the selected theme and font.
        def display(m):
            return re.sub(LITERAL, lambda t: label(t[0]), m[0])
        body = re.sub(
            rf'(?:return @\[{LITERAL}(?:,{LITERAL})+\]\[section\]|'
            rf'(?:cell\.textLabel\.text|control\.accessibilityLabel)=family\?{LITERAL}:{LITERAL}|'
            rf'NSArray \*labels=family\?@\[[^;\n]+|NSArray \*names=@\[[^;\n]+|'
            rf'NSString \*label=tag==1\?[^;\n]+|increase\?{LITERAL}:{LITERAL},label\.lowercaseString|'
            rf'cell\.textLabel\.text=tag==2\?\[NSString stringWithFormat:[^;\n]+)', display, body)
        body = re.sub(r'titleForFooterInSection:\(NSInteger\)section \{[^}]*\}',
                      lambda m: re.sub(rf'return ({LITERAL});', display, m[0]), body)
    body = FORMAT.sub(lambda m: m[1]+label(m[2])+",", body)
    combined = body + code[end:]
    if combined == code:
        return text
    return '#import "RBLocalization.h"\n' + re.sub(r"[@~]<\d+>", restore, combined)


def quote(value):
    return json.dumps(value, ensure_ascii=False)


def generate(root, output, stage=None):
    if stage and (not stage.is_dir() or root.resolve() == stage.resolve()):
        raise ValueError("Choose a separate staging directory")
    entries = {}
    rewrites = {}
    for source in sorted(root.glob("*.m")):
        if "Validation" in source.stem:
            continue
        target = stage / source.name if stage else source
        if stage and target.is_symlink():
            raise ValueError("Invalid staged source " + source.name)
        if stage and not target.exists():
            target = source
        text = target.read_text(encoding="utf-8")
        converted = convert(source.stem, text, entries)
        if stage and text != converted:
            # A hard link can also alias the source checkout. Only a separate
            # regular file in this staging directory may be rewritten.
            if (not target.is_file() or target.stat().st_nlink != 1
                    or target.resolve().parent != stage.resolve()):
                raise ValueError("Missing or invalid staged source " + source.name)
            rewrites[target] = converted
    compiler = runpy.run_path(str(HERE / "prepare-user-guide.py"))["compile_guide"]
    guide = plistlib.loads(compiler((root / "USER-GUIDE.md").read_text(encoding="utf-8")))
    for chapter in guide:
        for key in [chapter["title"], *chapter["text"].splitlines()]:
            if key:
                entries.setdefault(key, None)
    lines = [
        "# Minstrel Text. Save a UTF-8 copy with a .po extension.",
        "# Set Language to your language code. Keep printf placeholders in order.",
        "# Empty translations fall back to the original English.",
        "# Only the six Plural-Forms rules below are accepted. Pick one and",
        "# use msgstr[0] through msgstr[nplurals - 1] on each plural entry.",
        "# nplurals=1; plural=0;",
        "# nplurals=2; plural=n != 1;",
        "# nplurals=2; plural=n > 1;",
        "# nplurals=3; plural=n==1?0:n>=2&&n<=4?1:2;",
        "# nplurals=3; plural=n%10==1&&n%100!=11?0:n%10>=2&&n%10<=4&&(n%100<10||n%100>=20)?1:2;",
        "# nplurals=6; plural=n==0?0:n==1?1:n==2?2:n%100>=3&&n%100<=10?3:n%100>=11?4:5;",
        'msgid ""', 'msgstr ""', r'"Language: en\n"',
        r'"Content-Type: text/plain; charset=UTF-8\n"',
        r'"Plural-Forms: nplurals=2; plural=(n != 1);\n"', ""]
    for key, plural in sorted(entries.items()):
        if max(len(key.encode()), len((plural or "").encode())) > 8192:
            raise ValueError("Translation key exceeds the device limit")
        lines.append("msgid " + quote(key))
        if plural:
            lines += ["msgid_plural " + quote(plural), 'msgstr[0] ""', 'msgstr[1] ""']
        else:
            lines.append('msgstr ""')
        lines.append("")
    data = "\n".join(lines).encode()
    if len(entries) > 4096 or len(data) > 1024*1024:
        raise ValueError("Translator template exceeds import bounds")
    for path, converted in rewrites.items():
        path.write_text(converted, encoding="utf-8")
    output.write_bytes(data)
    return len(entries)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--stage", type=Path)
    args = parser.parse_args()
    print("Translation keys:", generate(args.source, args.output, args.stage))
