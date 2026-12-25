#!/usr/bin/env python3
"""Exercise the same bounded PO decoder as the app and its staging transform."""
from contextlib import nullcontext
import os
from pathlib import Path
from unittest.mock import patch
import runpy
import shlex
import shutil
import subprocess
import tempfile
import unittest

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
PREPARE = runpy.run_path(str(HERE / "prepare-localization.py"))
GENERATE, CONVERT = PREPARE["generate"], PREPARE["convert"]
HEADER = r'''msgid ""
msgstr ""
"Language: pt_BR\n"
"Content-Type: text/plain; charset=UTF-8\n"
"Plural-Forms: nplurals=2; plural=(n != 1);\n"

'''
PROGRAM = r'''
#include <stdio.h>
#ifdef _WIN32
#include <io.h>
#include <fcntl.h>
#endif
#include "RBLocalizationPO.h"
static unsigned char input[RBPOFileLimit+1];
static int visit(void *ctx,const RBPOEntry *entry){
    if (!strcmp(entry->idText,"declined")) return 0;
    if (entry->value[0][0]) {
        ++*(unsigned *)ctx;
        printf("%s=%s\n",entry->idText,entry->value[0]);
    }
    return 1;
}
int main(void){
#ifdef _WIN32
    /* Pass raw PO bytes to the decoder and preserve its exact line endings. */
    if (_setmode(_fileno(stdin), _O_BINARY) < 0 ||
        _setmode(_fileno(stdout), _O_BINARY) < 0) return 100;
#endif
    const size_t count=fread(input,1,sizeof(input),stdin);
    unsigned translated=0;
    RBPOInfo info;
    RBPOResult result=RBPORead(input,count,visit,&translated,&info);
    if(result!=RBPOGood)return result;
    printf("%s:%u/%u:%u:%u ",info.language,translated,info.entries,info.rule,info.forms);
    unsigned tests[]={0,1,2,7,12,22,101};
    for(size_t i=0;i<sizeof(tests)/sizeof(*tests);++i)printf("%u",RBPOIndex(info.rule,tests[i]));
    return 0;
}
'''


class LocalizationTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.folder = Path(temp.name)
        cls.parser = cls.folder / "parse"
        source = cls.folder / "test.c"
        source.write_text(PROGRAM, encoding="utf-8")
        subprocess.run([*shlex.split(os.environ.get("CC", "cc")), "-std=c99", "-Wall",
                        "-Wextra", "-Werror", "-I", ROOT, source, "-o", cls.parser], check=True)

    def decode(self, raw, expected=0):
        data = raw.encode() if isinstance(raw, str) else raw
        result = subprocess.run([self.parser], input=data, capture_output=True)
        self.assertEqual(result.returncode, expected, (data[:240], result.stderr[:240]))
        return result.stdout.decode()

    def test_header_continuations_fuzzy_and_empty(self):
        text = HEADER + r'''#, fuzzy
msgid "Ignore"
msgstr "%n"
# translator comment
msgid "Done"
msgstr "Ótimo"
" \"fim\""
msgid "Cancel"
msgstr ""
'''
        self.assertEqual(self.decode("\ufeff" + text.replace("\n", "\r\n")),
                         'Done=Ótimo "fim"\npt-br:1/3:2:2 1011111')
        self.decode(HEADER + 'msgid "declined"\nmsgstr "No"\n', 7)

    def test_plural_rules(self):
        for rule, value in (("1; plural=0", "0000000"),
                            ("2; plural=(n != 1)", "1011111"),
                            ("2; plural=(n > 1)", "0011111"),
                            ("3; plural=n==1?0:n>=2&&n<=4?1:2", "2012222"),
                            ("3; plural=n%10==1&&n%100!=11?0:n%10>=2&&n%10<=4&&(n%100<10||n%100>=20)?1:2", "2012210"),
                            ("6; plural=n==0?0:n==1?1:n==2?2:n%100>=3&&n%100<=10?3:n%100>=11?4:5", "0123445")):
            with self.subTest(rule=rule):
                data = HEADER.replace("2; plural=(n != 1)", rule)
                data += 'msgid "%@ item"\nmsgid_plural "%@ items"\n'
                data += "".join('msgstr[%d] "%%@ unit %d"\n' % (i, i) for i in range(int(rule[0])))
                self.assertTrue(self.decode(data).endswith(":" + rule[0] + " " + value))
                self.decode(data.rsplit("msgstr[", 1)[0], 5 if rule[0] != "1" else 3)
        self.decode(HEADER.replace("(n != 1)", "(n / 0)"), 5)
        self.decode(HEADER + 'msgid "day"\nmsgid_plural "days"\nmsgstr[0] "jour"\nmsgstr[1] ""', 5)

    def test_formats(self):
        source = HEADER + 'msgid "%@ %.2f%% %ld"\nmsgstr '
        self.decode(source + '"Page %@ %.2f%% %ld."')
        for bad in ("%@ %.2f %ld", "%@ %f%% %ld", "%@ %.2f%% %n", "%@ %.2f%% %*ld",
                    "%@ %.2f%% %ld %@", "%ld %.2f%% %@", "text", "%@ %.2f%% %l"):
            with self.subTest(bad=bad):
                self.decode(source + '"' + bad + '"', 6)
        self.decode(HEADER + 'msgid "Library"\nmsgstr "%n"', 6)

    def test_reject_invalid_data(self):
        for bad in ("..", "../xx", "fr/../../x", "en_%", "fr--CA", "fr-", "f", "123", "ab-" + "x"*30):
            self.decode(HEADER.replace("pt_BR", bad), 4)
        self.decode(HEADER.replace("UTF-8", "ISO-8859-1"), 2)
        for bad in (b"\x00", b"\xc0\x80", b"\xed\xa0\x80", b"\xf4\x90\x80\x80", b"\xc2"):
            self.decode(HEADER.encode() + bad, 2)
        for bad in ('msgid "a"\nmsgstr "x', 'msgctxt "test"', 'msgid "a"\nmsgstr "\\q"',
                    'msgid "a"\nmsgstr "x" junk', 'msgid "a"\nmsgstr "abc\\'):
            self.decode(HEADER + bad, 3)
        self.decode(b" " * (1024*1024+1), 1)
        self.decode(HEADER + 'msgid "a"\nmsgstr "' + "é"*4097 + '"', 1)
        self.decode(HEADER + 'msgid "a"\nmsgstr ""\n' * 4097, 1)

    def test_only_fixed_ui_is_rewritten(self):
        text = r'''// label.text=@"Ignored";
book.title=@"Not a caption";
editor.text=@"Initial";
label.text=book.title;
label.accessibilityLabel=@"Page";
label.text=RBL(@"Done");
[button setTitle:@"Next" forState:UIControlStateNormal];
NSString *s=@"SELECT title FROM books WHERE id = ?";
NSDictionary *keys=@{@"title":@"Untouched"};
- (void)showMore {
items=@[@{@"id":@"protocol",@"title":@"Contents",@"detail":@"Choose a chapter"}];
[self presentSelection:@"More"];
}
- (void)tick:(NSTimer *)timer {
label.text=@"Diagnostic";
}
'''
        entries = {}
        transformed = CONVERT("main", text, entries)
        self.assertEqual(set(entries), {"Page", "Done", "Next", "Contents", "Choose a chapter", "More"})
        self.assertIn('RBLSet(label,@"text",@"Done");', transformed)
        self.assertIn('RBLSet(button,@"normalTitle",@"Next");', transformed)
        for line in text.splitlines():
            if not any(k in line for k in entries):
                self.assertIn(line, transformed)
        self.assertEqual(CONVERT("RBStorage", text, {}), text)

    def test_template_and_staging(self):
        stage = self.folder / "stage"
        stage.mkdir()
        sources = list(ROOT.glob("*.m"))
        for path in sources:
            shutil.copyfile(path, stage / path.name)
        out = stage / "template.pot"
        original = (ROOT / "main.m").read_bytes()
        count = GENERATE(ROOT, out, stage)
        self.assertGreater(count, 100)
        self.assertEqual(original, (ROOT / "main.m").read_bytes())
        staged_main = (stage / "main.m").read_text(encoding="utf-8")
        self.assertIn("RBLSet(", staged_main)
        self.assertIn('RBLTrackButton([self button:RBL(@"Open Library")', staged_main)
        self.assertIn('@"icon":@"search"', staged_main)
        library = (stage / "RBLibraryController.m").read_text(encoding="utf-8")
        self.assertIn('RBLPlural(@"%@ book",@"%@ books",self.records.count)', library)
        self.assertIn('dequeueReusableCellWithIdentifier:@"book"', library)
        controls = (stage / "RBReadingUI.m").read_text(encoding="utf-8")
        self.assertIn('@[@"day",@"sepia",@"night"]', controls)
        self.assertIn('RBL(@"Sepia")', controls)
        transport = (stage / "RBPlaybackControls.m").read_text(encoding="utf-8")
        self.assertIn('RBL(@"Follow text with narration")', transport)
        for icon in ("skip-back", "skip-forward"):
            self.assertIn(f'RBReaderIconForOptions(@"{icon}",24,options)', transport)
            self.assertNotIn(f'RBL(@"{icon}")', transport)
        self.assertNotIn("RBL(RBL(", transport)
        self.assertIn(f"en:0/{count}:2:2 ", self.decode(out.read_bytes()))
        for key in ("Language", "Replay introduction", "Reading and listening progress", "%@ topic"):
            self.assertIn(f'msgid "{key}"', out.read_text(encoding="utf-8"))
        copy = self.folder / "copy.pot"
        GENERATE(ROOT, copy)
        self.assertEqual(out.read_bytes(), copy.read_bytes())
        with self.assertRaises(ValueError):
            GENERATE(ROOT, copy, ROOT)
        target = stage / "main.m"
        target.unlink()
        with self.assertRaises(ValueError):
            GENERATE(ROOT, copy, stage)
        # Test a real alias on both platforms, including Windows accounts
        # without the privilege to create symbolic links.
        outside = self.folder / "outside.m"
        outside.write_bytes(original)
        os.link(outside, target)
        with self.assertRaises(ValueError):
            GENERATE(ROOT, copy, stage)
        self.assertEqual(original, outside.read_bytes())
        target.unlink()
        context = nullcontext()
        try:
            target.symlink_to(ROOT / "main.m")
        except OSError as err:
            if os.name != "nt" or getattr(err, "winerror", None) != 1314:
                raise
            # Only mock the OS response for this specific unprivileged case.
            target.write_bytes(original)
            original_check = Path.is_symlink
            context = patch.object(Path, "is_symlink",
                                   lambda path: path == target or original_check(path))
        with context, self.assertRaises(ValueError):
            GENERATE(ROOT, copy, stage)
        self.assertEqual(original, (ROOT / "main.m").read_bytes())


if __name__ == "__main__":
    unittest.main(verbosity=2)
