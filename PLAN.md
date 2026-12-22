# pofonts: plan

## Decisions

1. **Made from polout's font modules** (2026-12-07; polout's decision
   45, poroff's decision 12). All five move (`OpenType`,
   `OpenTypeCff`, `OpenTypeAgl`, `OpenTypeSubset`, `OpenTypePS`),
   with the charstring interpreter, subsetting and PostScript output,
   which poroff will want later; they keep their names. BSD 3-Clause,
   relicensed by their author from polout's GPL 3. The Adobe Glyph
   List stays under Adobe's Apache License 2.0.
2. **The reading layer, not the rules.** What a program chooses
   (which scripts' features, how a pair's kerns combine, which boxes,
   how a glyph is found by name) is the program's; the library gives
   the means: the table directory, checked reads, the tables' fields,
   GSUB and GPOS walked as scripts, language systems, features,
   lookups, coverage and class definitions, every `cmap` mapping, and
   `post`'s names in each format.
3. **Failures have kinds** (from poroff's choices at its 5.3): a
   failure is a kind with a detail (a table's tag, an offset, a
   format), so that poroff can give heirloom's diagnostic for each,
   not only a `bad` flag.

## Phase 1: the move [done 2026-12-07]

1. The five modules copied from polout (at c3d2433), their licence
   paragraphs changed and nothing else; the test fonts and
   `OpenTypeSubsetTest` copied, its file reading moved from Lout's
   `LoutIO` to poc's `Files`; `tools/mkglyphlist` without its check
   of Lout's character maps, which is polout's. `make test` passes on
   Fedora, poc 0.17.0 (2026-12-07). [done]
2. polout takes the library from `~/.local/lib/poc` and drops its
   copies; it passes `make test` (247 cases and every unit test) on
   Fedora, poc 0.17.0 (2026-12-07). [done]
3. The rules move out: polout's to a module of its own, built on what
   the library exports; failure kinds; the walkers and readers poroff's
   `otf.c` needs (every `cmap` mapping, `post` formats 2.5 and 3,
   `name` strings, `OS/2`, `head`, `maxp`, the `kern` table's
   subtables, GSUB single substitutions). The library's own tests
   for each.
   State (2026-12-07, poc 0.17.0): polout's rules are its
   `LoutOpenType` (GPL 3), whose font record extends `OpenType.Font`,
   and polout passes `make test` with it (247 cases and every unit
   test, `OpenTypeTest`'s expected output unchanged). `OpenType` is
   now the reading layer alone: failure kinds (`Error`: kind, tag,
   index, offset, text), checked reads that keep the first bad
   offset, the directory, `head`, `maxp`, `hhea`, `hmtx`, `OS/2`,
   `post` (formats 1, 2, 2.5, 3), `name`, `cmap` (formats 4 and 12,
   every subtable), `glyf`, `CFF`, `kern` (format 0), and GSUB and
   GPOS walked (scripts, language systems, features, lookups,
   extensions, coverage, class definitions, value records, pair
   adjustment, single substitution, ligatures). `OpenTypeSubset.Tag`
   takes the font's name. `test/OpenTypeTest.Mod` tests it in two
   parts: a dump of the four test fonts, matched line for line by an
   independent reader written in Python (struct, with fontforge's
   glyph names) and spot-checked with HarfBuzz's `hb-shape`; and
   fonts built in the test, whose values are known by construction,
   for what the test fonts lack (`post` 2.5 and a cut format 2,
   `cmap` 12, `OS/2` 2, a required feature, extension lookups, single
   substitution, pair adjustment format 1, every failure kind), 231
   checks. `make test` passes on Fedora, poc 0.17.0, 2026-12-07. [done]
4. Installed and tested on the six BSD hosts, with polout's tests
   there.
   State (2026-12-07): from `git archive`s of pofonts 8088433 and
   polout cfd2eaa, on the six BSD hosts, pofonts' `gmake test` passes,
   `gmake install` puts it in `~/.local/lib/poc`, and polout's `gmake
   test` then passes (every unit test; 241 of 241 cases, 6 skipped because
   the hosts' `en_US.UTF-8` doesn't collate as glibc's does). [done]

## Phase 2: what poroff's dpdf asked for [done 2026-12-17]

poroff's Phase 16.4 (dpdf, ditroff to PDF, which embeds OpenType and
TrueType fonts) works around three things the library lacked
(2026-12-17); the user chose to add all three. New procedures only:
nothing poroff or polout uses changes.

1. `OpenTypeCff.FontName`: the font's name, from the CFF's Name INDEX
   ("" if it is empty or marked deleted, its first byte 0).
2. `OpenTypeCff.Cid`: a glyph's CID, from the charset, in a CID-keyed
   font (-1 otherwise). `GlyphName` still gives "" for a CID-keyed
   font: a name such as poroff's `cid00123` is the program's choice
   (decision 2).
3. `OpenType.PostScriptName`: name ID 6, after `ReadName`, checked
   against the specification's rules for it (the `name` chapter): the
   first record, in the table's order, of Macintosh Roman (platform 1,
   encoding 0) or UTF-16BE (platforms 0 and 3), of 1 to 63 printable
   ASCII characters and none of `[](){}<>/%`. A record whose string
   lies outside the file is passed over, unread. This is the format's
   rule, not a program's, so it belongs here; poroff's own `PsName`
   took platform 1 of any encoding and had no 63-character limit.

State (2026-12-17, poc 0.21.0): the three are written; `OpenTypeTest`
checks them on built cases (name tables of good and bad names; bare
CFF tables, one CID-keyed, with known CIDs and names), and Part 1
prints each test font's PostScript name and CFF font name, matched
against an independent Python read of the files. `make test` passes
on Fedora. Installed on Fedora (2026-12-17): polout's `make test` passes
(252 of 252 cases, every unit test), and poroff's, rebuilt from clean,
passes, with valgrind clean on dpdf's 73 cases and dpost's 183.
On the BSD hosts (2026-12-17, poc 0.21.0), from `git archive`s of
pofonts 931ee94 and polout 01fad3c, on the five x86 ones: pofonts' `gmake
test` passes, `gmake install` puts it in `~/.local/lib/poc`, and polout's
`gmake test` then passes (make's exit status 0, no `FAIL` and no
`assertion failed`; 246 of 246 cases, 6 skipped, as counted on the FreeBSD
and NetBSD hosts). On Debian arm64 (Raspberry Pi OS, the same day and
commits), the same, once polibz (41f9ec9, its tests passing) was installed
there for polout: 249 of 249 cases, 3 skipped. On FreeBSD 15.1 arm64 (with
the user's leave), the same: 246 of 246 cases, 6 skipped. [done]

## Phase 3: CID-keyed fonts in PostScript, for polout [done 2026-12-17]

polout gave its warning 49.24 for a CID-keyed CFF font in PostScript,
since `OpenTypePS` made only Type 42 and FontType 2 fonts, keyed by
name. The user chose to embed them (polout's decision 51, 2026-12-17).

1. `OpenTypePS.CidType3`: the subset, which `OpenTypeCff.Subset` gives
   an identity charset, is defined as a CIDFont by `FontSetInit`'s
   `StartData` (under the name in its Name INDEX, which `StartData`
   uses, not the one it is given). Over it is a FontType 3 font, under
   the name the program asks for, with the program's encoding and a
   `Glyphs` dictionary that maps each glyph's name to its CID and its
   width from `hmtx`. Its `BuildGlyph` sets the CIDFont, scaled to
   the font's units, and shows the CID with `glyphshow`. Since the
   font is keyed by name, a program's re-encoding, `glyphshow` by name
   and `charpath` work on it as they do on a Type 42 or FontType 2
   font. It needs LanguageLevel 3.

It is tested by polout's cases (`otf-cid`, with a CID-keyed font that
polout's `tools/mkcidfont` makes from PoloutTestSerif.otf, whose
glyphs are in two FDs), and since 2026-12-17 by a test here.

2. `test/OpenTypePSTest.Mod` tests `Type42`, `Type2` and `CidType3`,
   none of which had a test here: a subset of PoloutTestSans.ttf,
   PoloutTestSerif.otf and PoloutTestSerifCid.otf (copied from
   polout) is written as each, its glyphs shown by their own names
   and one by a second name. The resource's text is printed, its data
   lines counted, and its data decoded: Type 42's strings must be the
   subset, each no longer than the specification allows, and the
   ASCII85 must be `/name length StartData ` and the subset. Then the
   failures: each CFF writer given the other kind of CFF font, a glyph
   not in the subset, a TrueType subset cut short. Each resource is
   written with a page that shows its glyphs by code and by
   `glyphshow` (`build/test/ps-sans.ps`, `ps-serif.ps`, `ps-cid.ps`),
   which ghostscript 10.06.0 drew as expected on Fedora (2026-12-17).

State (2026-12-17, poc 0.21.0): written; `make test` passes here, and,
installed, polout's `make test` and `make valgrind` (255 cases) on
Fedora. On the five x86 BSD hosts, from tarballs of
the working trees, this library's `gmake test` passes, `gmake
install` puts it in `~/.local/lib/poc`, and polout's `gmake test`
then passes (249 cases, 6 skipped). FreeBSD arm64 not run. [done]

## Phase 4: the Adobe Glyph List's entries, for poroff

poroff's troff finds a glyph for a Unicode code by the code's names,
from heirloom's table of 841; the user chose to add the Adobe Glyph
List's (poroff's PLAN.md, Phase 17.1, #1a, 2026-12-18), for which it
needs the list's names by code, the other way from `Unicode`.

1. `OpenTypeAgl.Count` and `OpenTypeAgl.Entry(i, s, c)`: entry i in
   byte order of the names, its name and Unicode, FALSE for one of the
   81 names that stand for a sequence (`dalethatafpatah`, U+05D3
   U+05B2), its code then the first, as `Unicode` gives it.
   `tools/mkglyphlist` marks those (`Q` in place of `E`).
   `test/OpenTypeAglTest.Mod` checks the count, the sequences, the
   order and that each entry agrees with `Unicode`; the sequences'
   check fails with the marks taken out.

State (2026-12-18, poc 0.21.0): `make test` passes on Fedora.

## The first release

The user's choices (2026-12-22, `#1b #2a #3a #4a`): a first release,
0.1.0, before those of the programs that use it, with a signed source
archive, `NEWS.md` and a signed tag (AGENTS.md, "Making a release"), and
with no person's paths or host names in the tracked files.
