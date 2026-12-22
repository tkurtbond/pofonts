# AGENTS.md

Notes for agents (and people) working in this repository.

## What this is

pofonts is an Oberon-2 library, built with poc, the Peaseblossom
Oberon Compiler, for reading OpenType, TrueType and CFF fonts. It was
polout's (its Phase 14.3) and was moved here
on 2026-12-07 to be shared with poroff,
whose translated modules are heirloom's CDDL code, which polout's GPL
can't be linked with: polout's decision 45, poroff's decision 12.
The user relicensed the modules, their own work, to BSD 3-Clause.

The plan, and each phase's state, is [PLAN.md](PLAN.md).

## The rule that shapes it

The library reads; each program's rules are its own. polout follows
the AFM files fontforge writes (features of latn else DFLT, a pair's
kerns summed over lookups, glyph boxes from the charstrings, glyphs
found by name through the Adobe Glyph List). poroff follows heirloom's
`otf.c` (every DFLT and latn script, every pair added, no box for CFF
glyphs, its own glyph names). Nothing that is one program's choice
belongs here: give the caller the means to make it.

A bad font is never a halt. Every read is checked against the file's
length; a failure is reported to the caller as a kind with a detail
(a table's tag, an offset, a format), so that each program can give
its own diagnostic (poroff gives heirloom's words).

## Build and test

`GNUmakefile`, on pounix's model (its header comment documents it):
`make`, `make test`, `make install`, `make uninstall`, `make clean`.
The size model is `-OC` only. `POC_LIBRARY_PATH` is unexported, and
the tests take the library from `build/lib`, never an installed one.

A test is `test/<Name>Test.Mod`, run in `build/test` (it reads
`../../test/fonts`), its standard output compared with
`test/<Name>Test.expected`. It fails on a nonzero exit status, on
anything written to standard error, or on a line beginning `FAIL`.
`OpenTypeTest` dumps the test fonts (its expected output was checked
against a reader written independently in Python, PLAN.md 1.3) and
builds small fonts of its own, byte by byte, for what they lack;
a new reader gets a built case whose values are known by
construction, not taken from the code's output.

The test fonts are polout's (`test/fonts/README`), and the tools that
made them are still polout's (`tools/mktestfonts`, `tools/mkcfftest`,
`tools/mkbadfont`, `tools/mkafm`). `tools/mkglyphlist` writes
`src/OpenTypeAgl.Mod` from texlive's `glyphlist.txt`.

## Who uses it

- **polout**, for its OpenType and TrueType fonts and the subsets it
  embeds. polout's tests must pass after any change here (`make test`
  there, after `make install` here).
- **poroff**, for its port of heirloom's `otf.c` (its Phase 5.3).

Install it again on each machine after a change either program needs,
as pounix is: on Fedora and on the six BSD hosts that poroff's and
pounix's AGENTS.md list.

## Conventions

The sibling projects' (their `AGENTS.md`):

- **Claim only what has been verified**, with the date and version.
- **Throwaway work goes outside the repository**, in a directory for
  the session, removed when done.
- **Comments explain why.** Each module's first comment says what it
  reads, its sources (the specifications), and its licence.
- **Record decisions in PLAN.md as they happen.**
- **Commit only when asked.** Commit messages are short and say why.

## Making a release

A release is a signed tag, `vx.y.z`, and a GitHub release with the
source tarball, `pofonts-x.y.z.tar.gz` (HEAD's tracked files and `COMMIT`),
`SHA256SUMS` (its SHA-256 sum) and `SHA256SUMS.asc` (that file signed
with gpg by the user). The version is `VERSION` in the `GNUmakefile`;
`NEWS.md` has a section for each release, `## x.y.z (yyyy-mm-dd)`,
newest first. `dist.mk` has the targets. To release:

1. Write its section in `NEWS.md`, headed `(unreleased)` until the day it
   is released, which `make dist` refuses; then `make set-version
   NEW=x.y.z` sets `VERSION` and gives the section the version and date.
2. `make test` here and on the BSD hosts.
3. Commit ("pofonts x.y.z") and push, when the user agrees.
4. `make distcheck`: it makes the tarball and tests it unpacked. The
   same commit gives the same tarball.
5. The user signs: `GPG_TTY=$(tty) make dist-sign`, then `git tag -s
   vx.y.z -m "pofonts x.y.z"` and `git push origin vx.y.z`.
6. Publish, when the user agrees: `gh release create vx.y.z
   build/dist/{pofonts-x.y.z.tar.gz,SHA256SUMS,SHA256SUMS.asc} --title
   "pofonts x.y.z" --notes-file <notes>`, the notes being `NEWS.md`'s
   section and how to verify (README.md's "Releases").
