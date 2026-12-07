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

## Phase 1: the move [in progress]

1. The five modules copied from polout (at c3d2433), their licence
   paragraphs changed and nothing else; the test fonts and
   `OpenTypeSubsetTest` copied, its file reading moved from Lout's
   `LoutIO` to poc's `Files`; `tools/mkglyphlist` without its check
   of Lout's character maps, which is polout's. `make test` passes on
   atla, poc 0.17.0 (2026-12-07). [done]
2. polout takes the library from `~/.local/lib/poc` and drops its
   copies; it passes `make test` (247 cases and every unit test) on
   atla, poc 0.17.0 (2026-12-07). [done]
3. The rules move out: polout's to a module of its own, built on what
   the library exports; failure kinds; the walkers and readers poroff's
   `otf.c` needs (every `cmap` mapping, `post` formats 2.5 and 3,
   `name` strings, `OS/2`, `head`, `maxp`, the `kern` table's
   subtables, GSUB single substitutions). The library's own tests
   for each.
4. Installed and tested on the six BSD hosts, with polout's tests
   there.
