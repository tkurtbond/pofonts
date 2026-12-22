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

It was written for [polout](https://github.com/tkurtbond/polout), a port
of Lout, and moved here to be shared with
[poroff](https://github.com/tkurtbond/poroff), a port of the Heirloom
Documentation Tools.

**Status:** polout and poroff both read their fonts through it. It is
tested on Linux, FreeBSD, NetBSD and OpenBSD. [NEWS.md](NEWS.md) says
what each release has, [PLAN.md](PLAN.md) how it came about, and
[AGENTS.md](AGENTS.md) has the working notes.

## Requirements

- poc; this release is tested with 0.21.0.
- Nothing beyond poc's runtime.

## Building and installing

    make            # the library and the tests, in build/
    make test       # runs the tests
    make install    # into ~/.local/lib/poc, for -OC; PREFIX or POCLIBDIR
    make uninstall

A program then finds the library with `poc -OC -library-path
~/.local/lib/poc`. The library records the poc that built it: install
it again after upgrading poc.

## Releases

[NEWS.md](NEWS.md) says what is in each release. Each on GitHub has the
source, `pofonts-x.y.z.tar.gz`, its SHA-256 sum in `SHA256SUMS`, and
`SHA256SUMS.asc`, that file signed with gpg by T. Kurt Bond's key,
`2A83 B710 14EF CA1C 8F30  FB40 E4C8 24CF 66BC 045C`. To check a
download:

    gpg --verify SHA256SUMS.asc SHA256SUMS
    sha256sum -c SHA256SUMS                  # Linux, FreeBSD
    cksum -a sha256 -c SHA256SUMS            # NetBSD (silent if it matches)
    sha256 -C SHA256SUMS pofonts-x.y.z.tar.gz      # OpenBSD

The release's tag, `vx.y.z`, is signed with the same key.

## License

BSD 3-Clause (LICENSE), but for the Adobe Glyph List in
`src/OpenTypeAgl.Mod` (Apache License 2.0) and the test fonts
(`test/fonts/README`).
