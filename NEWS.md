# pofonts's news

What changed in each release, newest first.

## 0.1.0 (unreleased)

The first release. It is tested with poc 0.21.0, and a library works
only with the poc that built it. An interface may still change before
1.0.0, and this file will say when one does.

OpenType, TrueType and CFF fonts read, under `-OC`:

- `OpenType`: a font's table directory and tables, every read checked
  against the file's length.
- `OpenTypeCff`: a CFF table's INDEXes, DICTs, charset, strings and
  charstrings, and subsets of it.
- `OpenTypeAgl`: the Adobe Glyph List.
- `OpenTypeSubset`: a subset of a font, for embedding.
- `OpenTypePS`: a font written as PostScript, Type 42 or Type 2 (CFF).
