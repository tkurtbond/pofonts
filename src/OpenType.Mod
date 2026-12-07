MODULE OpenType;
(* OpenType: what polout needs of an OpenType or TrueType font file, for
   fonts named by their @Metrics files (PLAN.md, Phase 14.3.2): the
   table directory and the tables head, hhea, maxp, OS/2, post, name,
   cmap, hmtx, loca, glyf, kern, GPOS and GSUB, read for the metrics,
   kerning and ligatures that an AFM file would give, and for the
   subsets that the back ends embed.

   It is given the file's bytes and does no input or output, and it
   imports nothing of Lout's (decision 27), so that poroff may take it
   for its own fonts. Values are in the font's units (unitsPerEm to
   the em); Thousandths turns them into an AFM file's.

   A bad font is never a halt: every read is checked against the
   file's length, and one outside it reads 0 and sets bad, which Open
   reports, and which a caller checks after its queries. Rules chosen
   where the format leaves a choice, so that polout's metrics are the
   AFM file's that fontforge writes (PLAN.md, 14.3.2):

   - the GSUB and GPOS features are those of script latn, if the table
     has it, else DFLT, and of its default language;
   - a pair's kern is the sum, over the kern feature's lookups in
     LookupList order, of the first value1 XAdvance that a subtable of
     each gives the pair; the kern table (format 0, its horizontal
     subtables summed) only when GPOS gives no kern lookup;
   - liga's ligatures are given in lookup, subtable and ligature set
     order;
   - a glyph is found by its name in the CFF table's charset, if the
     font has CFF outlines and is not CID-keyed, else in post (formats
     1 and 2), and else through the Unicode of its name (uniXXXX,
     uXXXX to uXXXXXX, or the Adobe Glyph List's, OpenTypeAgl) in
     cmap (format 12, else 4); where two glyphs have one name, the
     first is found (fontforge renames the later ones);
   - a glyph's box is its outline's: glyf's xMin to yMax for TrueType,
     and the curves' own, extrema included, for CFF (OpenTypeCff,
     which runs the charstrings).

   Sources: Apple's TrueType Reference Manual and Microsoft's OpenType
   specification, version 1.9.1, chapters "The OpenType font file",
   "OpenType layout common table formats", "GPOS", "GSUB" and the
   tables' own; Adobe Glyph List Specification, version 2.0, for glyph
   names' Unicode.

   Written for polout (its PLAN.md, Phase 14.3), and moved here, to be
   shared with poroff (polout's decision 45, poroff's decision 12):
   BSD 3-Clause (LICENSE). *)

IMPORT Agl := OpenTypeAgl, Cff := OpenTypeCff;

CONST
  (* outlines *)
  trueType* = 1; cff* = 2;

  maxTables = 64;
  gposKern = 1; gsubLiga = 2;

TYPE
  Bytes* = Cff.Bytes;
  Ints* = POINTER TO ARRAY OF LONGINT;
  Name = POINTER TO ARRAY OF CHAR;
  Names = POINTER TO ARRAY OF Name;

  (* liga's ligature of components c[0 .. n-1] into glyph lig *)
  Ligature* = POINTER TO LigatureDesc;
  LigatureDesc* = RECORD
    c-: Ints; n-: LONGINT;
    lig-: LONGINT;
    next-: Ligature
  END;

  Font* = POINTER TO FontDesc;
  FontDesc* = RECORD
    data-: Bytes; len-: LONGINT;
    bad-: BOOLEAN;                  (* a read fell outside the file *)
    outlines-: INTEGER;             (* trueType or cff *)
    numGlyphs-: LONGINT;
    (* head *)
    unitsPerEm-: LONGINT;
    xMin-, yMin-, xMax-, yMax-: LONGINT;
    longLoca: BOOLEAN;
    (* hhea *)
    ascender-, descender-, lineGap-: LONGINT;
    numHMetrics: LONGINT;
    (* OS/2, if hasOS2; xHeight and capHeight only from version 2 *)
    hasOS2-: BOOLEAN;
    os2Version-, weightClass-, fsType-: LONGINT;
    typoAscender-, typoDescender-: LONGINT;
    xHeight-, capHeight-: LONGINT;  (* 0 if not given *)
    (* post *)
    italicAngle-: REAL;
    underlinePosition-, underlineThickness-: LONGINT;
    isFixedPitch-: BOOLEAN;
    postFormat-: LONGINT;           (* 10000H times its version *)
    (* name *)
    psName-: ARRAY 128 OF CHAR;     (* nameID 6, or "" *)
    (* the table directory *)
    nTables: LONGINT;
    tag: ARRAY maxTables OF ARRAY 5 OF CHAR;
    off, size: ARRAY maxTables OF LONGINT;
    hmtx, loca, glyf, glyfLen, cffOff-, cffLen-: LONGINT;
    cmap4, cmap12: LONGINT;         (* the subtables' offsets, or -1 *)
    kernTab: LONGINT;               (* the kern table's, or -1 *)
    kernLookups, ligaLookups: Ints; (* the lookups' offsets *)
    nKern, nLiga: LONGINT;
    cffFont-: Cff.Cff;              (* the CFF table, if cff *)
    names: Names;                   (* each glyph's name, or NIL *)
    order: Ints                     (* the glyphs in their names' order *)
  END;

VAR
  mac: ARRAY 258 OF ARRAY 18 OF CHAR;  (* the Macintosh glyph names *)
  macN: LONGINT;

(* Reading, checked *)

PROCEDURE U8(f: Font; i: LONGINT): LONGINT;
BEGIN
  IF (i < 0) OR (i >= f.len) THEN f.bad := TRUE; RETURN 0 END;
  RETURN ORD(f.data[i])
END U8;

PROCEDURE U16(f: Font; i: LONGINT): LONGINT;
BEGIN
  IF (i < 0) OR (i + 2 > f.len) THEN f.bad := TRUE; RETURN 0 END;
  RETURN ORD(f.data[i]) * 256 + ORD(f.data[i + 1])
END U16;

PROCEDURE S16(f: Font; i: LONGINT): LONGINT;
  VAR v: LONGINT;
BEGIN
  v := U16(f, i);
  IF v >= 32768 THEN DEC(v, 65536) END;
  RETURN v
END S16;

PROCEDURE U32(f: Font; i: LONGINT): LONGINT;
BEGIN
  IF (i < 0) OR (i + 4 > f.len) THEN f.bad := TRUE; RETURN 0 END;
  RETURN U16(f, i) * 65536 + U16(f, i + 2)
END U32;

PROCEDURE S32(f: Font; i: LONGINT): LONGINT;
  VAR v: LONGINT;
BEGIN
  v := U32(f, i);
  IF v >= 80000000H THEN DEC(v, 100000000H) END;
  RETURN v
END S32;

(* c, twice as long *)
PROCEDURE Grow(c: Ints): Ints;
  VAR d: Ints; i: LONGINT;
BEGIN
  NEW(d, 2 * LEN(c^));
  FOR i := 0 TO LEN(c^) - 1 DO d[i] := c[i] END;
  RETURN d
END Grow;

(* Whether d[i .. i+3] is t *)
PROCEDURE IsTag(f: Font; i: LONGINT; t: ARRAY OF CHAR): BOOLEAN;
  VAR k: LONGINT;
BEGIN
  IF (i < 0) OR (i + 4 > f.len) THEN f.bad := TRUE; RETURN FALSE END;
  FOR k := 0 TO 3 DO
    IF f.data[i + k] # t[k] THEN RETURN FALSE END
  END;
  RETURN TRUE
END IsTag;

(* The table tagged t: its offset and length, FALSE if there is none *)
PROCEDURE Table*(f: Font; t: ARRAY OF CHAR; VAR o, n: LONGINT): BOOLEAN;
  VAR i: LONGINT;
BEGIN
  FOR i := 0 TO f.nTables - 1 DO
    IF f.tag[i] = t THEN o := f.off[i]; n := f.size[i]; RETURN TRUE END
  END;
  o := -1; n := 0; RETURN FALSE
END Table;

(* Whether the font has table t *)
PROCEDURE Has*(f: Font; t: ARRAY OF CHAR): BOOLEAN;
  VAR o, n: LONGINT;
BEGIN RETURN Table(f, t, o, n)
END Has;

(* v font units in thousandths of an em: truncated toward zero
   (mode 0), floored (mode -1) or ceiled (mode 1) *)
PROCEDURE Thousandths*(f: Font; v: LONGINT; mode: INTEGER): LONGINT;
  VAR p, q: LONGINT;
BEGIN
  p := v * 1000; q := p DIV f.unitsPerEm;  (* DIV floors *)
  IF (q * f.unitsPerEm # p) & ((mode = 1) OR (mode = 0) & (p < 0)) THEN
    INC(q)
  END;
  RETURN q
END Thousandths;

(* v font units in thousandths of an em, floored (mode -1), ceiled
   (mode 1) or rounded to the nearest, a half up (mode 0) *)
PROCEDURE ThousandthsReal*(f: Font; v: LONGREAL; mode: INTEGER): LONGINT;
  VAR q: LONGREAL; r: LONGINT;
BEGIN
  q := v * 1000 / f.unitsPerEm;
  IF mode = 0 THEN q := q + 0.5 END;
  r := ENTIER(q);
  IF (mode = 1) & (r < q) THEN INC(r) END;
  RETURN r
END ThousandthsReal;

(* Coverage and class tables *)

(* The coverage index of glyph g in the coverage table at c, or -1 *)
PROCEDURE Coverage(f: Font; c, g: LONGINT): LONGINT;
  VAR fmt, n, lo, hi, m, v, r: LONGINT;
BEGIN
  fmt := U16(f, c); n := U16(f, c + 2);
  lo := 0; hi := n;
  IF fmt = 1 THEN
    WHILE lo < hi DO
      m := (lo + hi) DIV 2; v := U16(f, c + 4 + 2 * m);
      IF v = g THEN RETURN m
      ELSIF v < g THEN lo := m + 1
      ELSE hi := m
      END;
      IF f.bad THEN RETURN -1 END
    END
  ELSIF fmt = 2 THEN
    WHILE lo < hi DO
      m := (lo + hi) DIV 2; r := c + 4 + 6 * m;
      IF g < U16(f, r) THEN hi := m
      ELSIF g > U16(f, r + 2) THEN lo := m + 1
      ELSE RETURN U16(f, r + 4) + g - U16(f, r)
      END;
      IF f.bad THEN RETURN -1 END
    END
  END;
  RETURN -1
END Coverage;

(* The glyphs of the coverage table at c, in index order *)
PROCEDURE Covered(f: Font; c: LONGINT; VAR gs: Ints; VAR n: LONGINT);
  VAR fmt, k, i, r, s, e, x: LONGINT;
BEGIN
  fmt := U16(f, c); k := U16(f, c + 2); n := 0;
  IF fmt = 1 THEN
    NEW(gs, k + 1);
    FOR i := 0 TO k - 1 DO gs[i] := U16(f, c + 4 + 2 * i) END;
    n := k
  ELSIF fmt = 2 THEN
    n := 0;
    FOR i := 0 TO k - 1 DO
      r := c + 4 + 6 * i; e := U16(f, r + 2); x := U16(f, r + 4);
      IF x + e - U16(f, r) + 1 > n THEN n := x + e - U16(f, r) + 1 END
    END;
    NEW(gs, n + 1);
    FOR i := 0 TO n - 1 DO gs[i] := -1 END;
    FOR i := 0 TO k - 1 DO
      r := c + 4 + 6 * i; s := U16(f, r); e := U16(f, r + 2);
      x := U16(f, r + 4);
      WHILE s <= e DO gs[x] := s; INC(s); INC(x) END
    END
  ELSE NEW(gs, 1)
  END
END Covered;

(* The class of glyph g in the class definition at c, 0 if none *)
PROCEDURE Class(f: Font; c, g: LONGINT): LONGINT;
  VAR fmt, n, lo, hi, m, r: LONGINT;
BEGIN
  fmt := U16(f, c);
  IF fmt = 1 THEN
    lo := U16(f, c + 2); n := U16(f, c + 4);
    IF (g >= lo) & (g < lo + n) THEN RETURN U16(f, c + 6 + 2 * (g - lo)) END
  ELSIF fmt = 2 THEN
    n := U16(f, c + 2); lo := 0; hi := n;
    WHILE lo < hi DO
      m := (lo + hi) DIV 2; r := c + 4 + 6 * m;
      IF g < U16(f, r) THEN hi := m
      ELSIF g > U16(f, r + 2) THEN lo := m + 1
      ELSE RETURN U16(f, r + 4)
      END;
      IF f.bad THEN RETURN 0 END
    END
  END;
  RETURN 0
END Class;

(* The number of bytes of a value record of format v *)
PROCEDURE ValueSize(v: LONGINT): LONGINT;
  VAR n: LONGINT;
BEGIN
  n := 0;
  WHILE v # 0 DO
    IF ODD(v) THEN INC(n, 2) END;
    v := v DIV 2
  END;
  RETURN n
END ValueSize;

(* The XAdvance of the value record of format v at r, 0 if it has
   none *)
PROCEDURE XAdvance(f: Font; v, r: LONGINT): LONGINT;
BEGIN
  IF ODD(v DIV 4) THEN RETURN S16(f, r + ValueSize(v MOD 4))
  ELSE RETURN 0
  END
END XAdvance;

(* Layout tables: the lookups of one feature *)

(* The offsets of the lookups of feature feat in the layout table at t
   (GSUB or GPOS), for script latn if it has it, else DFLT, and its
   default language, in LookupList order; ext is the type of the
   extension lookup, whose subtables are given as the lookups they
   hold, of type want *)
PROCEDURE Lookups(f: Font; t: LONGINT; feat: ARRAY OF CHAR;
                  want, ext: LONGINT; VAR ls: Ints; VAR n: LONGINT);
  VAR sl, fl, ll, s, i, k, j, lang, nf, fi, ft, nl, li, nLookups: LONGINT;
    use: POINTER TO ARRAY OF BOOLEAN;
BEGIN
  n := 0; NEW(ls, 1);
  IF t < 0 THEN RETURN END;
  sl := t + U16(f, t + 4); fl := t + U16(f, t + 6); ll := t + U16(f, t + 8);
  (* the script *)
  s := -1;
  FOR i := 0 TO U16(f, sl) - 1 DO
    IF IsTag(f, sl + 2 + 6 * i, "latn") THEN s := sl + U16(f, sl + 6 + 6 * i) END
  END;
  IF s < 0 THEN
    FOR i := 0 TO U16(f, sl) - 1 DO
      IF IsTag(f, sl + 2 + 6 * i, "DFLT") THEN
        s := sl + U16(f, sl + 6 + 6 * i)
      END
    END
  END;
  IF (s < 0) OR (U16(f, s) = 0) OR f.bad THEN RETURN END;
  lang := s + U16(f, s);
  nLookups := U16(f, ll);
  NEW(use, nLookups + 1);
  FOR i := 0 TO nLookups - 1 DO use[i] := FALSE END;
  nf := U16(f, lang + 4);
  FOR k := 0 TO nf - 1 DO
    fi := U16(f, lang + 6 + 2 * k);
    IF fi < U16(f, fl) THEN
      IF IsTag(f, fl + 2 + 6 * fi, feat) THEN
        ft := fl + U16(f, fl + 6 + 6 * fi);
        nl := U16(f, ft + 2);
        FOR j := 0 TO nl - 1 DO
          li := U16(f, ft + 4 + 2 * j);
          IF li < nLookups THEN use[li] := TRUE END
        END
      END
    END;
    IF f.bad THEN RETURN END
  END;
  (* each lookup's subtables, through its extensions *)
  n := 0;
  FOR i := 0 TO nLookups - 1 DO
    IF use[i] THEN INC(n, U16(f, ll + U16(f, ll + 2 + 2 * i) + 4) + 1) END
  END;
  NEW(ls, n + 1); n := 0;
  FOR i := 0 TO nLookups - 1 DO
    IF use[i] THEN
      li := ll + U16(f, ll + 2 + 2 * i);
      (* each lookup is its subtables' offsets, then -1 *)
      FOR j := 0 TO U16(f, li + 4) - 1 DO
        s := li + U16(f, li + 6 + 2 * j);
        IF U16(f, li) = want THEN ls[n] := s; INC(n)
        ELSIF (U16(f, li) = ext) & (U16(f, s) = 1) & (U16(f, s + 2) = want) THEN
          ls[n] := s + U32(f, s + 4); INC(n)
        END
      END;
      ls[n] := -1; INC(n)
    END;
    IF f.bad THEN n := 0; RETURN END
  END
END Lookups;

(* Kerning *)

(* The kern that the pair adjustment subtable at s gives glyphs a and
   b, and whether it gives them one *)
PROCEDURE PairPos(f: Font; s, a, b: LONGINT; VAR k: LONGINT): BOOLEAN;
  VAR fmt, ci, v1, v2, ps, n, lo, hi, m, r, rec, c1, c2, n2: LONGINT;
BEGIN
  fmt := U16(f, s);
  IF (fmt # 1) & (fmt # 2) THEN RETURN FALSE END;
  ci := Coverage(f, s + U16(f, s + 2), a);
  IF ci < 0 THEN RETURN FALSE END;
  v1 := U16(f, s + 4); v2 := U16(f, s + 6);
  IF fmt = 1 THEN
    IF ci >= U16(f, s + 8) THEN RETURN FALSE END;
    ps := s + U16(f, s + 10 + 2 * ci);
    n := U16(f, ps);
    rec := 2 + ValueSize(v1) + ValueSize(v2);
    lo := 0; hi := n;
    WHILE lo < hi DO
      m := (lo + hi) DIV 2; r := ps + 2 + rec * m;
      IF U16(f, r) = b THEN k := XAdvance(f, v1, r + 2); RETURN TRUE
      ELSIF U16(f, r) < b THEN lo := m + 1
      ELSE hi := m
      END;
      IF f.bad THEN RETURN FALSE END
    END;
    RETURN FALSE
  ELSE
    c1 := Class(f, s + U16(f, s + 8), a);
    c2 := Class(f, s + U16(f, s + 10), b);
    n2 := U16(f, s + 14);
    IF (c1 >= U16(f, s + 12)) OR (c2 >= n2) THEN RETURN FALSE END;
    rec := ValueSize(v1) + ValueSize(v2);
    k := XAdvance(f, v1, s + 16 + (c1 * n2 + c2) * rec);
    RETURN TRUE
  END
END PairPos;

(* The kern of glyphs a and b, in font units, 0 if none *)
PROCEDURE Kern*(f: Font; a, b: LONGINT): LONGINT;
  VAR sum, k, i, n, nt, t, len, cov, lo, hi, m, r, key, x: LONGINT;
    done: BOOLEAN;
BEGIN
  sum := 0;
  IF f.nKern > 0 THEN
    i := 0; done := FALSE;
    WHILE i < f.nKern DO
      IF f.kernLookups[i] = -1 THEN done := FALSE
      ELSIF ~done & PairPos(f, f.kernLookups[i], a, b, k) THEN
        INC(sum, k); done := TRUE
      END;
      INC(i)
    END
  ELSIF f.kernTab >= 0 THEN
    nt := U16(f, f.kernTab + 2); t := f.kernTab + 4;
    key := a * 65536 + b;
    FOR i := 0 TO nt - 1 DO
      len := U16(f, t + 2); cov := U16(f, t + 4);
      (* format 0, horizontal, neither minimum nor cross-stream *)
      IF (cov DIV 256 = 0) & (cov MOD 8 = 1) THEN
        n := U16(f, t + 6); lo := 0; hi := n;
        WHILE lo < hi DO
          m := (lo + hi) DIV 2; r := t + 14 + 6 * m;
          x := U16(f, r) * 65536 + U16(f, r + 2);
          IF x = key THEN INC(sum, S16(f, r + 4)); lo := hi
          ELSIF x < key THEN lo := m + 1
          ELSE hi := m
          END;
          IF f.bad THEN RETURN 0 END
        END
      END;
      IF len < 6 THEN RETURN sum END;
      INC(t, len)
    END
  END;
  RETURN sum
END Kern;

(* Ligatures *)

(* liga's ligatures, in lookup, subtable and ligature set order *)
PROCEDURE Ligatures*(f: Font): Ligature;
  VAR head, tail, l: Ligature; i, s, set, nset, n, k, j, lg, cn, x: LONGINT;
    gs: Ints;
BEGIN
  head := NIL; tail := NIL;
  FOR i := 0 TO f.nLiga - 1 DO
    s := f.ligaLookups[i];
    IF (s >= 0) & (U16(f, s) = 1) THEN
      Covered(f, s + U16(f, s + 2), gs, n);
      nset := U16(f, s + 4);
      FOR k := 0 TO nset - 1 DO
        set := s + U16(f, s + 6 + 2 * k);
        FOR j := 0 TO U16(f, set) - 1 DO
          lg := set + U16(f, set + 2 + 2 * j);
          cn := U16(f, lg + 2);
          IF (k < n) & (gs[k] >= 0) & (cn >= 1) & ~f.bad THEN
            NEW(l); l.n := cn; NEW(l.c, cn); l.c[0] := gs[k];
            FOR x := 1 TO cn - 1 DO l.c[x] := U16(f, lg + 2 + 2 * x) END;
            l.lig := U16(f, lg); l.next := NIL;
            IF tail = NIL THEN head := l ELSE tail.next := l END;
            tail := l
          END
        END
      END
    END
  END;
  RETURN head
END Ligatures;

(* Glyphs *)

(* The advance width of glyph g *)
PROCEDURE Advance*(f: Font; g: LONGINT): LONGINT;
BEGIN
  IF (g < 0) OR (g >= f.numGlyphs) THEN RETURN 0
  ELSIF g < f.numHMetrics THEN RETURN U16(f, f.hmtx + 4 * g)
  ELSE RETURN U16(f, f.hmtx + 4 * (f.numHMetrics - 1))
  END
END Advance;

(* Where glyph g's data is in glyf, and its length, 0 if empty *)
PROCEDURE GlyfData*(f: Font; g: LONGINT; VAR o, n: LONGINT);
  VAR a, b: LONGINT;
BEGIN
  o := 0; n := 0;
  IF (f.outlines # trueType) OR (g < 0) OR (g >= f.numGlyphs) THEN RETURN END;
  IF f.longLoca THEN a := U32(f, f.loca + 4 * g); b := U32(f, f.loca + 4 * g + 4)
  ELSE a := 2 * U16(f, f.loca + 2 * g); b := 2 * U16(f, f.loca + 2 * g + 2)
  END;
  IF (b > a) & (b <= f.glyfLen) THEN o := f.glyf + a; n := b - a
  ELSIF b # a THEN f.bad := TRUE
  END
END GlyfData;

(* Bounding boxes: of the outlines' curves, as fontforge's AFM files
   give them, not of their points, as glyf's headers do *)

TYPE
  Bounds = RECORD
    empty: BOOLEAN;
    x0, y0, x1, y1: LONGREAL
  END;
  Matrix = RECORD a, b, c, d, e, f: LONGREAL END;  (* x' = ax + cy + e *)

PROCEDURE Include(VAR bb: Bounds; x, y: LONGREAL);
BEGIN
  IF bb.empty THEN bb.x0 := x; bb.x1 := x; bb.y0 := y; bb.y1 := y; bb.empty := FALSE
  ELSE
    IF x < bb.x0 THEN bb.x0 := x END; IF x > bb.x1 THEN bb.x1 := x END;
    IF y < bb.y0 THEN bb.y0 := y END; IF y > bb.y1 THEN bb.y1 := y END
  END
END Include;

(* The extremum of a quadratic's coordinates p0, p1, p2 inside the
   curve, in v, and whether it has one *)
PROCEDURE Extremum(p0, p1, p2: LONGREAL; VAR v: LONGREAL): BOOLEAN;
  VAR d, t: LONGREAL;
BEGIN
  d := p0 - 2 * p1 + p2;
  IF d = 0 THEN RETURN FALSE END;
  t := (p0 - p1) / d;
  IF (t <= 0) OR (t >= 1) THEN RETURN FALSE END;
  v := (1 - t) * (1 - t) * p0 + 2 * t * (1 - t) * p1 + t * t * p2;
  RETURN TRUE
END Extremum;

(* The quadratic from (x0, y0) through control (x1, y1) to (x2, y2) *)
PROCEDURE Quad(VAR bb: Bounds; x0, y0, x1, y1, x2, y2: LONGREAL);
  VAR v: LONGREAL;
BEGIN
  Include(bb, x2, y2);
  IF Extremum(x0, x1, x2, v) THEN Include(bb, v, y0) END;
  IF Extremum(y0, y1, y2, v) THEN Include(bb, x0, v) END
END Quad;

(* Glyph g's outline added to bb, through m; depth limits composites
   that name themselves *)
PROCEDURE AddGlyph(f: Font; g: LONGINT; m: Matrix; depth: INTEGER;
                   VAR bb: Bounds);
  CONST maxPoints = 65536;
  VAR o, len, nc, np, p, i, j, k, s, e, fl, rep, v, flags, x, y: LONGINT;
    xs, ys, ons: Ints; px, py, sx, sy, cx, cy, qx, qy, ux, uy: LONGREAL;
    ctrl: BOOLEAN; n: Matrix; a, b, c, d: LONGREAL;

  PROCEDURE T(x, y: LONGREAL; VAR u, v: LONGREAL);
  BEGIN u := m.a * x + m.c * y + m.e; v := m.b * x + m.d * y + m.f
  END T;

  PROCEDURE F2Dot14(i: LONGINT): LONGREAL;
  BEGIN RETURN S16(f, i) / 16384.0
  END F2Dot14;

BEGIN
  GlyfData(f, g, o, len);
  IF (len < 10) OR (depth > 16) OR f.bad THEN RETURN END;
  nc := S16(f, o);
  IF nc >= 0 THEN
    IF nc = 0 THEN RETURN END;
    np := U16(f, o + 10 + 2 * (nc - 1)) + 1;
    p := o + 10 + 2 * nc;
    p := p + 2 + U16(f, p);  (* past the instructions *)
    NEW(xs, np); NEW(ys, np); NEW(ons, np);
    (* the flags, with their repeats *)
    i := 0;
    WHILE (i < np) & ~f.bad DO
      fl := U8(f, p); INC(p); rep := 0;
      IF ODD(fl DIV 8) THEN rep := U8(f, p); INC(p) END;
      REPEAT ons[i] := fl; INC(i); DEC(rep) UNTIL (rep < 0) OR (i >= np)
    END;
    v := 0;
    FOR i := 0 TO np - 1 DO
      fl := ons[i];
      IF ODD(fl DIV 2) THEN
        IF ODD(fl DIV 16) THEN INC(v, U8(f, p)) ELSE DEC(v, U8(f, p)) END;
        INC(p)
      ELSIF ~ODD(fl DIV 16) THEN INC(v, S16(f, p)); INC(p, 2)
      END;
      xs[i] := v
    END;
    v := 0;
    FOR i := 0 TO np - 1 DO
      fl := ons[i];
      IF ODD(fl DIV 4) THEN
        IF ODD(fl DIV 32) THEN INC(v, U8(f, p)) ELSE DEC(v, U8(f, p)) END;
        INC(p)
      ELSIF ~ODD(fl DIV 32) THEN INC(v, S16(f, p)); INC(p, 2)
      END;
      ys[i] := v
    END;
    IF p > o + len THEN f.bad := TRUE END;
    IF f.bad THEN RETURN END;
    (* each contour, from an on-curve point, or from the midpoint of its
       last and first if it has none; one of a single point draws
       nothing (it is there for hinting), and fontforge leaves it out *)
    s := 0;
    FOR k := 0 TO nc - 1 DO
      e := U16(f, o + 10 + 2 * k);
      IF (e < s) OR (e >= np) THEN f.bad := TRUE; RETURN END;
      IF e = s THEN (* a single point *)
      ELSE
        j := s; WHILE (j <= e) & ~ODD(ons[j]) DO INC(j) END;
        IF j <= e THEN T(xs[j], ys[j], sx, sy)
        ELSE
          T(xs[e], ys[e], px, py); T(xs[s], ys[s], qx, qy);
          sx := (px + qx) / 2; sy := (py + qy) / 2; j := s - 1
        END;
        Include(bb, sx, sy);
        px := sx; py := sy; ctrl := FALSE;
        FOR i := 1 TO e - s + 1 DO
          x := s + (j - s + i) MOD (e - s + 1);
          T(xs[x], ys[x], qx, qy);
          IF ODD(ons[x]) THEN
            IF ctrl THEN Quad(bb, px, py, cx, cy, qx, qy) ELSE Include(bb, qx, qy) END;
            px := qx; py := qy; ctrl := FALSE
          ELSIF ctrl THEN
            ux := (cx + qx) / 2; uy := (cy + qy) / 2;
            Quad(bb, px, py, cx, cy, ux, uy);
            px := ux; py := uy; cx := qx; cy := qy
          ELSE cx := qx; cy := qy; ctrl := TRUE
          END
        END;
        IF ctrl THEN Quad(bb, px, py, cx, cy, sx, sy) END
      END;
      s := e + 1
    END
  ELSE
    p := o + 10;
    REPEAT
      flags := U16(f, p); g := U16(f, p + 2); INC(p, 4);
      IF ODD(flags) THEN x := S16(f, p); y := S16(f, p + 2); INC(p, 4)
      ELSE
        x := U8(f, p); y := U8(f, p + 1); INC(p, 2);
        IF x >= 128 THEN DEC(x, 256) END; IF y >= 128 THEN DEC(y, 256) END
      END;
      IF ~ODD(flags DIV 2) THEN x := 0; y := 0 END;  (* points matched: not done *)
      a := 1; b := 0; c := 0; d := 1;
      IF ODD(flags DIV 8) THEN a := F2Dot14(p); d := a; INC(p, 2)
      ELSIF ODD(flags DIV 40H) THEN a := F2Dot14(p); d := F2Dot14(p + 2); INC(p, 4)
      ELSIF ODD(flags DIV 80H) THEN
        a := F2Dot14(p); b := F2Dot14(p + 2); c := F2Dot14(p + 4);
        d := F2Dot14(p + 6); INC(p, 8)
      END;
      (* m after the component's own transformation *)
      n.a := m.a * a + m.c * b; n.b := m.b * a + m.d * b;
      n.c := m.a * c + m.c * d; n.d := m.b * c + m.d * d;
      T(x, y, n.e, n.f);
      AddGlyph(f, g, n, depth + 1, bb)
    UNTIL ~ODD(flags DIV 20H) OR (p >= o + len) OR f.bad
  END
END AddGlyph;

(* The CFF table, for a subset; NIL if the outlines are TrueType's *)
PROCEDURE CffOf*(f: Font): Cff.Cff;
BEGIN RETURN f.cffFont
END CffOf;

(* Glyph g's bounding box, all 0 if it is empty; FALSE if its outline
   cannot be read (a CFF charstring that cannot be run) *)
PROCEDURE Box*(f: Font; g: LONGINT; VAR x0, y0, x1, y1: LONGREAL): BOOLEAN;
  VAR bb: Bounds; m: Matrix;
BEGIN
  x0 := 0; y0 := 0; x1 := 0; y1 := 0;
  IF f.outlines = cff THEN RETURN Cff.Box(f.cffFont, g, x0, y0, x1, y1) END;
  m.a := 1; m.b := 0; m.c := 0; m.d := 1; m.e := 0; m.f := 0;
  bb.empty := TRUE;
  AddGlyph(f, g, m, 0, bb);
  IF ~bb.empty THEN x0 := bb.x0; y0 := bb.y0; x1 := bb.x1; y1 := bb.y1 END;
  RETURN TRUE
END Box;

(* The components of glyph g, if it is a composite: c[0 .. n-1] *)
PROCEDURE Components*(f: Font; g: LONGINT; VAR c: Ints; VAR n: LONGINT);
  VAR o, len, p, flags: LONGINT;
BEGIN
  n := 0; NEW(c, 4);
  GlyfData(f, g, o, len);
  IF (len < 10) OR (S16(f, o) >= 0) THEN RETURN END;
  p := o + 10;
  REPEAT
    flags := U16(f, p);
    IF n = LEN(c^) THEN c := Grow(c) END;
    c[n] := U16(f, p + 2); INC(n);
    INC(p, 4);
    IF ODD(flags) THEN INC(p, 4) ELSE INC(p, 2) END;  (* the arguments *)
    IF ODD(flags DIV 8) THEN INC(p, 2)                (* a scale *)
    ELSIF ODD(flags DIV 40H) THEN INC(p, 4)           (* x and y *)
    ELSIF ODD(flags DIV 80H) THEN INC(p, 8)           (* a 2 by 2 *)
    END
  UNTIL ~ODD(flags DIV 20H) OR (p >= o + len) OR f.bad
END Components;

(* Glyph names *)

(* Glyph g's name, "" if the font gives none *)
PROCEDURE GlyphName*(f: Font; g: LONGINT; VAR s: ARRAY OF CHAR);
BEGIN
  IF (f.names # NIL) & (g >= 0) & (g < f.numGlyphs) & (f.names[g] # NIL) THEN
    COPY(f.names[g]^, s)
  ELSE s[0] := 0X
  END
END GlyphName;

(* The glyph that cmap gives Unicode u, 0 if none *)
PROCEDURE Lookup*(f: Font; u: LONGINT): LONGINT;
  VAR c, n, lo, hi, m, r, seg, i, s, e, ro, g: LONGINT;
BEGIN
  IF u < 0 THEN RETURN 0 END;
  IF f.cmap12 >= 0 THEN
    c := f.cmap12; n := U32(f, c + 12); lo := 0; hi := n;
    WHILE lo < hi DO
      m := (lo + hi) DIV 2; r := c + 16 + 12 * m;
      IF u < U32(f, r) THEN hi := m
      ELSIF u > U32(f, r + 4) THEN lo := m + 1
      ELSE g := U32(f, r + 8) + u - U32(f, r);
        IF g < f.numGlyphs THEN RETURN g ELSE RETURN 0 END
      END;
      IF f.bad THEN RETURN 0 END
    END
  ELSIF (f.cmap4 >= 0) & (u < 65536) THEN
    c := f.cmap4; seg := U16(f, c + 6) DIV 2;
    FOR i := 0 TO seg - 1 DO
      e := U16(f, c + 14 + 2 * i);
      IF u <= e THEN
        s := U16(f, c + 16 + 2 * seg + 2 * i);
        IF u < s THEN RETURN 0 END;
        r := c + 16 + 6 * seg + 2 * i;  (* idRangeOffset[i] *)
        ro := U16(f, r);
        IF ro = 0 THEN g := (u + U16(f, c + 16 + 4 * seg + 2 * i)) MOD 65536
        ELSE
          g := U16(f, r + ro + 2 * (u - s));
          IF g # 0 THEN g := (g + U16(f, c + 16 + 4 * seg + 2 * i)) MOD 65536 END
        END;
        IF f.bad OR (g >= f.numGlyphs) THEN RETURN 0 ELSE RETURN g END
      END
    END
  END;
  RETURN 0
END Lookup;

(* The value of hexadecimal digits s[i .. j-1], -1 if one is not an
   upper case hexadecimal digit *)
PROCEDURE Hex(VAR s: ARRAY OF CHAR; i, j: LONGINT): LONGINT;
  VAR v: LONGINT;
BEGIN
  v := 0;
  WHILE i < j DO
    IF (s[i] >= "0") & (s[i] <= "9") THEN v := v * 16 + ORD(s[i]) - ORD("0")
    ELSIF (s[i] >= "A") & (s[i] <= "F") THEN v := v * 16 + ORD(s[i]) - ORD("A") + 10
    ELSE RETURN -1
    END;
    INC(i)
  END;
  RETURN v
END Hex;

(* The Unicode of glyph name s, as the Adobe Glyph List specification
   gives it for a single character: uniXXXX, uXXXX to uXXXXXX, or the
   list's; -1 if none *)
PROCEDURE NameUnicode*(s: ARRAY OF CHAR): LONGINT;
  VAR n, v: LONGINT;
BEGIN
  n := 0; WHILE (n < LEN(s)) & (s[n] # 0X) DO INC(n) END;
  v := -1;
  IF (n = 7) & (s[0] = "u") & (s[1] = "n") & (s[2] = "i") THEN
    v := Hex(s, 3, 7);
    IF (v >= 0D800H) & (v <= 0DFFFH) THEN v := -1 END
  ELSIF (n >= 5) & (n <= 7) & (s[0] = "u") THEN
    v := Hex(s, 1, n);
    IF (v >= 0D800H) & (v <= 0DFFFH) OR (v > 10FFFFH) THEN v := -1 END
  END;
  IF v < 0 THEN v := Agl.Unicode(s) END;
  RETURN v
END NameUnicode;

(* Sorting the glyphs by name, for GlyphByName *)
PROCEDURE SortNames(f: Font);
  VAR a, b, t: Ints; w, i, lo, mid, hi, p, q, k: LONGINT;

  PROCEDURE Le(x, y: LONGINT): BOOLEAN;
  BEGIN RETURN f.names[x]^ <= f.names[y]^
  END Le;

BEGIN
  NEW(a, f.numGlyphs + 1); NEW(b, f.numGlyphs + 1);
  k := 0;
  FOR i := 0 TO f.numGlyphs - 1 DO
    IF f.names[i] # NIL THEN a[k] := i; INC(k) END
  END;
  w := 1;
  WHILE w < k DO
    lo := 0;
    WHILE lo < k DO
      mid := lo + w; IF mid > k THEN mid := k END;
      hi := lo + 2 * w; IF hi > k THEN hi := k END;
      p := lo; q := mid; i := lo;
      WHILE i < hi DO
        IF (q >= hi) OR (p < mid) & Le(a[p], a[q]) THEN b[i] := a[p]; INC(p)
        ELSE b[i] := a[q]; INC(q)
        END;
        INC(i)
      END;
      lo := hi
    END;
    t := a; a := b; b := t; w := 2 * w
  END;
  NEW(f.order, k + 1);
  FOR i := 0 TO k - 1 DO f.order[i] := a[i] END;
  f.order[k] := -1
END SortNames;

(* The glyph named s: by its name, if the font names its glyphs, else
   through its Unicode and cmap; 0 (.notdef) if none *)
PROCEDURE GlyphByName*(f: Font; s: ARRAY OF CHAR): LONGINT;
  VAR lo, hi, m, n: LONGINT;
BEGIN
  IF f.names # NIL THEN
    IF f.order = NIL THEN SortNames(f) END;
    n := LEN(f.order^) - 1; lo := 0; hi := n;
    WHILE lo < hi DO
      m := (lo + hi) DIV 2;
      IF f.names[f.order[m]]^ < s THEN lo := m + 1 ELSE hi := m END
    END;
    IF (lo < n) & (f.names[f.order[lo]]^ = s) THEN RETURN f.order[lo] END
  END;
  RETURN Lookup(f, NameUnicode(s))
END GlyphByName;

(* Opening *)

PROCEDURE NewName(s: ARRAY OF CHAR): Name;
  VAR n, i: LONGINT; r: Name;
BEGIN
  n := 0; WHILE (n < LEN(s)) & (s[n] # 0X) DO INC(n) END;
  NEW(r, n + 1);
  FOR i := 0 TO n - 1 DO r[i] := s[i] END;
  r[n] := 0X;
  RETURN r
END NewName;

(* post's glyph names, of format 1 or 2 *)
PROCEDURE ReadPostNames(f: Font; p, plen: LONGINT);
  VAR i, n, k, x, q, end, j: LONGINT; str: Ints; nm: Name;
BEGIN
  NEW(f.names, f.numGlyphs + 1);
  FOR i := 0 TO f.numGlyphs - 1 DO f.names[i] := NIL END;
  IF f.postFormat = 10000H THEN
    FOR i := 0 TO f.numGlyphs - 1 DO
      IF i < macN THEN f.names[i] := NewName(mac[i]) END
    END
  ELSE  (* 20000H *)
    n := U16(f, p + 32);
    IF n > f.numGlyphs THEN n := f.numGlyphs END;
    (* the Pascal strings after the indexes, in order *)
    end := p + plen; q := p + 34 + 2 * U16(f, p + 32);
    k := 0; NEW(str, 64);
    WHILE (q < end) & ~f.bad DO
      IF k = LEN(str^) THEN str := Grow(str) END;
      str[k] := q; INC(k);
      INC(q, 1 + U8(f, q))
    END;
    IF q > end THEN f.bad := TRUE END;
    FOR i := 0 TO n - 1 DO
      x := U16(f, p + 34 + 2 * i);
      IF x < 258 THEN f.names[i] := NewName(mac[x])
      ELSIF x - 258 < k THEN
        q := str[x - 258]; NEW(nm, U8(f, q) + 1);
        FOR j := 0 TO U8(f, q) - 1 DO nm[j] := f.data[q + 1 + j] END;
        nm[U8(f, q)] := 0X;
        f.names[i] := nm
      END
    END
  END
END ReadPostNames;

(* The CFF table's glyph names, which are the font's, whatever post
   says, as fontforge takes them *)
PROCEDURE ReadCffNames(f: Font);
  VAR i: LONGINT; s: ARRAY 256 OF CHAR;
BEGIN
  NEW(f.names, f.numGlyphs + 1); f.order := NIL;
  FOR i := 0 TO f.numGlyphs - 1 DO
    Cff.GlyphName(f.cffFont, i, s);
    IF s # "" THEN f.names[i] := NewName(s) ELSE f.names[i] := NIL END
  END;
  IF f.cffFont.bad THEN f.bad := TRUE END
END ReadCffNames;

(* name's PostScript name (nameID 6): Windows's, in UTF-16, of which
   only ASCII is kept, else Macintosh's *)
PROCEDURE ReadName(f: Font; t: LONGINT);
  VAR n, so, i, r, best, plat, ln, o, k, j: LONGINT;
BEGIN
  f.psName := "";
  n := U16(f, t + 2); so := t + U16(f, t + 4);
  best := -1;
  FOR i := 0 TO n - 1 DO
    r := t + 6 + 12 * i;
    IF U16(f, r + 6) = 6 THEN
      plat := U16(f, r);
      IF (plat = 3) & ((best < 0) OR (U16(f, best) # 3)) THEN best := r
      ELSIF (plat = 1) & (best < 0) THEN best := r
      END
    END
  END;
  IF best < 0 THEN RETURN END;
  plat := U16(f, best); ln := U16(f, best + 8); o := so + U16(f, best + 10);
  k := 0; j := 0;
  IF plat = 3 THEN
    WHILE (j + 1 < ln) & (k < LEN(f.psName) - 1) DO
      IF (U8(f, o + j) = 0) & (U8(f, o + j + 1) > 32) & (U8(f, o + j + 1) < 127) THEN
        f.psName[k] := CHR(U8(f, o + j + 1)); INC(k)
      END;
      INC(j, 2)
    END
  ELSE
    WHILE (j < ln) & (k < LEN(f.psName) - 1) DO
      IF (U8(f, o + j) > 32) & (U8(f, o + j) < 127) THEN
        f.psName[k] := CHR(U8(f, o + j)); INC(k)
      END;
      INC(j)
    END
  END;
  f.psName[k] := 0X
END ReadName;

(* cmap's Unicode subtables: format 12 (Windows UCS-4, or Unicode),
   format 4 (Windows BMP, or Unicode) *)
PROCEDURE ReadCmap(f: Font; t: LONGINT);
  VAR n, i, r, plat, enc, s, fmt: LONGINT;
BEGIN
  f.cmap4 := -1; f.cmap12 := -1;
  n := U16(f, t + 2);
  FOR i := 0 TO n - 1 DO
    r := t + 4 + 8 * i;
    plat := U16(f, r); enc := U16(f, r + 2); s := t + U32(f, r + 4);
    IF (plat = 0) OR (plat = 3) & ((enc = 1) OR (enc = 10)) THEN
      fmt := U16(f, s);
      IF (fmt = 12) & (f.cmap12 < 0) THEN f.cmap12 := s
      ELSIF (fmt = 4) & (f.cmap4 < 0) THEN f.cmap4 := s
      END
    END
  END
END ReadCmap;

(* Opens the font in d[0 .. len-1]: FALSE, with why, if it is not one
   that can be read *)
PROCEDURE Open*(d: Bytes; len: LONGINT; VAR f: Font;
                VAR why: ARRAY OF CHAR): BOOLEAN;
  VAR i, r, o, n, t, tn, gsub, gpos: LONGINT;
BEGIN
  NEW(f); f.data := d; f.len := len; f.bad := FALSE;
  f.names := NIL; f.order := NIL; f.nTables := 0;
  f.nKern := 0; f.nLiga := 0; f.kernTab := -1;
  f.cmap4 := -1; f.cmap12 := -1; f.cffOff := -1; f.cffLen := 0;
  f.cffFont := NIL;
  IF len < 12 THEN COPY("not an OpenType or TrueType font", why); RETURN FALSE END;
  IF IsTag(f, 0, "ttcf") THEN
    COPY("a font collection, which cannot be read", why); RETURN FALSE
  ELSIF IsTag(f, 0, "OTTO") THEN f.outlines := cff
  ELSIF (U32(f, 0) = 10000H) OR IsTag(f, 0, "true") THEN f.outlines := trueType
  ELSE COPY("not an OpenType or TrueType font", why); RETURN FALSE
  END;
  n := U16(f, 4);
  IF n > maxTables THEN COPY("too many tables in font", why); RETURN FALSE END;
  FOR i := 0 TO n - 1 DO
    r := 12 + 16 * i;
    FOR t := 0 TO 3 DO f.tag[i][t] := CHR(U8(f, r + t)) END;
    f.tag[i][4] := 0X;
    o := U32(f, r + 8); tn := U32(f, r + 12);
    IF (o < 0) OR (tn < 0) OR (o + tn > len) THEN
      COPY("a table outside the font file", why); RETURN FALSE
    END;
    f.off[i] := o; f.size[i] := tn
  END;
  f.nTables := n;
  IF f.bad THEN COPY("font file ends early", why); RETURN FALSE END;

  IF ~Table(f, "head", t, tn) OR (tn < 54) THEN
    COPY("no head table in font", why); RETURN FALSE
  END;
  f.unitsPerEm := U16(f, t + 18);
  f.xMin := S16(f, t + 36); f.yMin := S16(f, t + 38);
  f.xMax := S16(f, t + 40); f.yMax := S16(f, t + 42);
  f.longLoca := S16(f, t + 50) = 1;
  IF (f.unitsPerEm < 16) OR (f.unitsPerEm > 16384) THEN
    COPY("bad unitsPerEm in font", why); RETURN FALSE
  END;

  IF ~Table(f, "maxp", t, tn) OR (tn < 6) THEN
    COPY("no maxp table in font", why); RETURN FALSE
  END;
  f.numGlyphs := U16(f, t + 4);
  IF f.numGlyphs = 0 THEN COPY("no glyphs in font", why); RETURN FALSE END;

  IF ~Table(f, "hhea", t, tn) OR (tn < 36) THEN
    COPY("no hhea table in font", why); RETURN FALSE
  END;
  f.ascender := S16(f, t + 4); f.descender := S16(f, t + 6);
  f.lineGap := S16(f, t + 8); f.numHMetrics := U16(f, t + 34);
  IF (f.numHMetrics = 0) OR (f.numHMetrics > f.numGlyphs) THEN
    COPY("bad numberOfHMetrics in font", why); RETURN FALSE
  END;
  IF ~Table(f, "hmtx", f.hmtx, tn)
      OR (tn < 4 * f.numHMetrics + 2 * (f.numGlyphs - f.numHMetrics)) THEN
    COPY("no hmtx table in font, or a short one", why); RETURN FALSE
  END;

  f.hasOS2 := Table(f, "OS/2", t, tn) & (tn >= 78);
  f.xHeight := 0; f.capHeight := 0;
  IF f.hasOS2 THEN
    f.os2Version := U16(f, t); f.weightClass := U16(f, t + 4);
    f.fsType := U16(f, t + 8);
    f.typoAscender := S16(f, t + 68); f.typoDescender := S16(f, t + 70);
    IF (f.os2Version >= 2) & (tn >= 90) THEN
      f.xHeight := S16(f, t + 86); f.capHeight := S16(f, t + 88)
    END
  END;

  f.italicAngle := 0; f.underlinePosition := 0;
  f.underlineThickness := 0; f.isFixedPitch := FALSE; f.postFormat := 0;
  IF Table(f, "post", t, tn) & (tn >= 32) THEN
    f.postFormat := U32(f, t);
    f.italicAngle := S32(f, t + 4) / 65536.0;
    f.underlinePosition := S16(f, t + 8);
    f.underlineThickness := S16(f, t + 10);
    f.isFixedPitch := U32(f, t + 12) # 0;
    IF (f.postFormat = 10000H) OR (f.postFormat = 20000H) & (tn >= 34) THEN
      ReadPostNames(f, t, tn)
    END
  END;

  IF Table(f, "name", t, tn) THEN ReadName(f, t) ELSE f.psName := "" END;
  IF Table(f, "cmap", t, tn) THEN ReadCmap(f, t) END;

  IF f.outlines = trueType THEN
    IF ~Table(f, "loca", f.loca, tn) OR ~Table(f, "glyf", f.glyf, f.glyfLen) THEN
      COPY("no glyf or loca table in font", why); RETURN FALSE
    END;
    IF f.longLoca & (tn < 4 * (f.numGlyphs + 1))
        OR ~f.longLoca & (tn < 2 * (f.numGlyphs + 1)) THEN
      COPY("a short loca table in font", why); RETURN FALSE
    END
  ELSIF ~Table(f, "CFF ", f.cffOff, f.cffLen) THEN
    COPY("no CFF table in font", why); RETURN FALSE
  ELSIF ~Cff.Open(d, f.cffOff, f.cffLen, f.cffFont, why) THEN RETURN FALSE
  ELSIF f.cffFont.numGlyphs # f.numGlyphs THEN
    COPY("CFF and maxp disagree on the number of glyphs", why); RETURN FALSE
  ELSIF ~f.cffFont.cid THEN ReadCffNames(f)
  END;

  IF ~Table(f, "GSUB", gsub, tn) THEN gsub := -1 END;
  IF ~Table(f, "GPOS", gpos, tn) THEN gpos := -1 END;
  Lookups(f, gpos, "kern", 2, 9, f.kernLookups, f.nKern);
  Lookups(f, gsub, "liga", 4, 7, f.ligaLookups, f.nLiga);
  IF (f.nKern = 0) & Table(f, "kern", t, tn) & (U16(f, t) = 0) THEN
    f.kernTab := t
  END;

  IF f.bad THEN COPY("font file damaged", why); RETURN FALSE END;
  RETURN TRUE
END Open;

PROCEDURE M(s: ARRAY OF CHAR);
  VAR i, j: LONGINT;
BEGIN
  (* s is names separated by spaces *)
  i := 0;
  WHILE s[i] # 0X DO
    j := 0;
    WHILE (s[i] # " ") & (s[i] # 0X) DO mac[macN][j] := s[i]; INC(i); INC(j) END;
    mac[macN][j] := 0X; INC(macN);
    WHILE s[i] = " " DO INC(i) END
  END
END M;

BEGIN
  (* the Macintosh standard order of post formats 1 and 2 *)
  macN := 0;
  M(".notdef .null nonmarkingreturn space exclam quotedbl numbersign");
  M("dollar percent ampersand quotesingle parenleft parenright asterisk");
  M("plus comma hyphen period slash zero one two three four five six");
  M("seven eight nine colon semicolon less equal greater question at");
  M("A B C D E F G H I J K L M N O P Q R S T U V W X Y Z");
  M("bracketleft backslash bracketright asciicircum underscore grave");
  M("a b c d e f g h i j k l m n o p q r s t u v w x y z");
  M("braceleft bar braceright asciitilde Adieresis Aring Ccedilla Eacute");
  M("Ntilde Odieresis Udieresis aacute agrave acircumflex adieresis");
  M("atilde aring ccedilla eacute egrave ecircumflex edieresis iacute");
  M("igrave icircumflex idieresis ntilde oacute ograve ocircumflex");
  M("odieresis otilde uacute ugrave ucircumflex udieresis dagger degree");
  M("cent sterling section bullet paragraph germandbls registered");
  M("copyright trademark acute dieresis notequal AE Oslash infinity");
  M("plusminus lessequal greaterequal yen mu partialdiff summation");
  M("product pi integral ordfeminine ordmasculine Omega ae oslash");
  M("questiondown exclamdown logicalnot radical florin approxequal Delta");
  M("guillemotleft guillemotright ellipsis nonbreakingspace Agrave");
  M("Atilde Otilde OE oe endash emdash quotedblleft quotedblright");
  M("quoteleft quoteright divide lozenge ydieresis Ydieresis fraction");
  M("currency guilsinglleft guilsinglright fi fl daggerdbl");
  M("periodcentered quotesinglbase quotedblbase perthousand Acircumflex");
  M("Ecircumflex Aacute Edieresis Egrave Iacute Icircumflex Idieresis");
  M("Igrave Oacute Ocircumflex apple Ograve Uacute Ucircumflex Ugrave");
  M("dotlessi circumflex tilde macron breve dotaccent ring cedilla");
  M("hungarumlaut ogonek caron Lslash lslash Scaron scaron Zcaron");
  M("zcaron brokenbar Eth eth Yacute yacute Thorn thorn minus multiply");
  M("onesuperior twosuperior threesuperior onehalf onequarter");
  M("threequarters franc Gbreve gbreve Idotaccent Scedilla scedilla");
  M("Cacute cacute Ccaron ccaron dcroat");
  ASSERT(macN = 258, 105)
END OpenType.
