# pofonts - OpenType, TrueType and CFF fonts for poc

This software is developed with the aid of AI.

An Oberon-2 library for reading OpenType, TrueType and CFF font files,
for poc, the [Peaseblossom](https://github.com/tkurtbond/peaseblossom)
Oberon compiler:

- `OpenType`: an OpenType or TrueType font's table directory and its
  tables (`head`, `hhea`, `maxp`, `OS/2`, `post`, `name`, `cmap`,
  `hmtx`, `loca`, `glyf`, `kern`, `GPOS`, `GSUB`), every read checked
  against the file's length;
- `OpenTypeCff`: a CFF table's INDEXes, DICTs, charset and strings,
  its Type 2 charstrings run for glyph boxes, and subsets of it;
- `OpenTypeAgl`: the Adobe Glyph List, the Unicode of a glyph name;
- `OpenTypeSubset`: a subset of an OpenType or TrueType font, for
  embedding;
- `OpenTypePS`: a font written as PostScript, Type 42 or Type 2 (CFF).

The library reads; the rules a program applies to what it reads (which
scripts' features, how kerns combine, which boxes) are the program's.
It does no input or output: it is given a font file's bytes.

It was written for [polout](../polout), a port of Lout, and moved here
to be shared with [poroff](../poroff), a port of the Heirloom
Documentation Tools.

**Status: begun 2026-12-07.** The modules are polout's, moved, and
split into the reading layer, here, and polout's rules, which are
polout's `LoutOpenType`; tested on atla and six BSD hosts
(2026-12-07). poroff's use of it is next. See
[PLAN.md](PLAN.md); [AGENTS.md](AGENTS.md) has the working notes.

## Requirements

- poc 0.17.0.
- Nothing beyond poc's runtime.

## Building and installing

    make            # the library and the tests, in build/
    make test       # runs the tests
    make install    # into ~/.local/lib/poc, for -OC; PREFIX or POCLIBDIR
    make uninstall

A program then finds the library with `poc -OC -library-path
~/.local/lib/poc`. The library records the poc that built it: install
it again after upgrading poc.

## License

BSD 3-Clause (LICENSE), but for the Adobe Glyph List in
`src/OpenTypeAgl.Mod` (Apache License 2.0) and the test fonts
(`test/fonts/README`).
