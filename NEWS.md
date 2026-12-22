# pofonts's news

What changed in each release, newest first.

## 0.1.0 (unreleased)

The first release. pofonts reads OpenType, TrueType and CFF fonts, and
writes subsets of them for embedding, in Oberon-2 programs built with
poc, the Peaseblossom Oberon Compiler. It was written for polout, a port
of Lout, and is shared with poroff, a port of the Heirloom
Documentation Tools.

It is given a font file's bytes and does no input or output itself. It
checks every read against the file's length, so a damaged font is
reported and never halts the program. It gives what is in the font;
which features to apply, and how, is left to the program.

- `OpenType`: the table directory and the tables for metrics, names,
  characters, outlines, kerning (`kern` and `GPOS`) and substitution
  (`GSUB`).
- `OpenTypeCff`: CFF fonts' glyph names and outlines' boxes, and subsets
  of them.
- `OpenTypeSubset`: a font cut down to the glyphs used, for a PDF or
  PostScript file.
- `OpenTypePS`: such a subset as a PostScript font.
- `OpenTypeAgl`: the Adobe Glyph List, from glyph names to Unicode.

It works under poc's `-OC` size model only, and needs nothing beyond
poc's runtime. It is tested with poc 0.21.0 on Linux, FreeBSD, NetBSD
and OpenBSD. The Adobe Glyph List is under the Apache License 2.0, and
the test fonts have their own licences (`test/fonts/README`).
`make install` puts it in `~/.local/lib/poc`; a library works only
with the poc that built it, so install it again after upgrading poc.
Interfaces may still change.
