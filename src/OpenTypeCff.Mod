MODULE OpenTypeCff;
(* OpenTypeCff: the CFF table of an OpenType font, whose outlines are
   PostScript's (PLAN.md, Phase 14.3.3): its INDEXes and DICTs, its
   charset, which names the glyphs, and its Type 2 charstrings, run
   to give each glyph's bounding box, and the subroutines and seac
   components that each glyph uses, which a subset must keep.

   Like OpenType, which uses it, it is given the bytes and does no
   input or output, and it imports nothing of Lout's (decision 27). A
   read outside the table reads 0 and sets bad; a charstring that
   cannot be run (a stack overflow, a subroutine out of range or
   nested too deep, an unknown operator) makes Box return FALSE.

   Boxes are those of the curves, cubic extrema included, not of their
   points, as fontforge's AFM files give them; a contour that only
   moves draws nothing and adds no point. The hints are counted, for
   hintmask's bytes, and otherwise ignored. seac (endchar with four
   arguments) draws the base glyph and the accent, at its offset, both
   found through Standard Encoding and the charset. random, which no
   real font uses, gives 0.5, so that a box is the same each time.

   Not read: CFF2, and a CFF of more than one font. A CID-keyed font
   (with ROS) is read, through FDSelect and FDArray for its local
   subroutines, but its glyphs have no names: Cid gives their CIDs.

   Sources: Adobe Technical Note 5176, "The Compact Font Format
   Specification", version 1.0 (2003), whose Appendix A gives the
   standard strings and Appendix B Standard Encoding, here written
   from ghostscript's copies (gs_css_e.ps, and its StandardEncoding);
   Adobe Technical Note 5177, "The Type 2 Charstring Format" (2000).

   Written for polout (its PLAN.md, Phase 14.3), and moved here, to be
   shared with poroff (polout's decision 45, poroff's decision 12):
   BSD 3-Clause (LICENSE). *)

CONST
  nStd = 391;         (* standard strings *)
  topDict = 0; fontDict = 1; privateDict = 2;  (* CopyDict's kinds *)
  maxStack = 48;      (* Type 2's argument stack *)
  maxDepth = 10;      (* subroutine nesting *)
  maxFDs = 256;

TYPE
  Bytes* = POINTER TO ARRAY OF CHAR;
  Used* = POINTER TO ARRAY OF BOOLEAN;
  Widths* = POINTER TO ARRAY OF LONGINT;

  Index = RECORD
    count, offSize, offs, data: LONGINT  (* data: before entry 0's start *)
  END;

  FD = RECORD
    fs, fe, ps, pe: LONGINT;  (* its font DICT (if CID-keyed), its private DICT *)
    subrs: Index;          (* count 0 if none *)
    bias: LONGINT;
    nominal: LONGINT;      (* nominalWidthX *)
    used-: Used            (* the local subroutines used, by Mark *)
  END;

  Cff* = POINTER TO CffDesc;
  CffDesc* = RECORD
    d: Bytes; base, end: LONGINT;  (* the table: d[base .. end-1] *)
    bad-: BOOLEAN;
    cid-: BOOLEAN;                 (* CID-keyed: no glyph names *)
    numGlyphs-: LONGINT;
    names: Index;                  (* the Name INDEX, of one entry *)
    strings, gsubrs, charStrings: Index;
    gbias: LONGINT;
    ts, te: LONGINT;               (* the top DICT *)
    charset: LONGINT;              (* its offset, or 0 for ISOAdobe *)
    fdSelect: LONGINT;             (* its offset, or -1 *)
    nFDs: LONGINT;
    fd: POINTER TO ARRAY OF FD;
    gUsed-: Used                   (* the global subroutines used *)
  END;

  Name* = POINTER TO ARRAY OF CHAR;
  Names* = POINTER TO ARRAY OF Name;

  (* a growing byte buffer, for writing a subset *)
  Buf = RECORD b: Bytes; n: LONGINT END;
  Offs = POINTER TO ARRAY OF LONGINT;

  (* a DICT's operands for one operator *)
  Operands = RECORD n: LONGINT; v: ARRAY maxStack OF LONGREAL END;

  Bounds = RECORD
    empty: BOOLEAN;
    x0, y0, x1, y1: LONGREAL
  END;

  (* a charstring run *)
  State = RECORD
    st: ARRAY maxStack OF LONGREAL; sp: LONGINT;
    trans: ARRAY 32 OF LONGREAL;
    x, y, dx, dy: LONGREAL;        (* the point; the offset, for seac *)
    nStems: LONGINT;
    widthDone, drawn: BOOLEAN;     (* drawn: the contour has drawn *)
    fd: LONGINT;
    mark: BOOLEAN;                 (* note the subroutines used *)
    base, accent: LONGINT;         (* seac's, or -1 *)
    bb: Bounds
  END;

VAR
  std: ARRAY nStd OF ARRAY 20 OF CHAR;
  stdN: LONGINT;
  stdEnc: ARRAY 256 OF INTEGER;    (* Standard Encoding: code to SID *)

(* Reading, checked against the table's bounds *)

PROCEDURE U8(c: Cff; i: LONGINT): LONGINT;
BEGIN
  IF (i < c.base) OR (i >= c.end) THEN c.bad := TRUE; RETURN 0 END;
  RETURN ORD(c.d[i])
END U8;

PROCEDURE U16(c: Cff; i: LONGINT): LONGINT;
BEGIN RETURN U8(c, i) * 256 + U8(c, i + 1)
END U16;

PROCEDURE UN(c: Cff; i, n: LONGINT): LONGINT;
  VAR v: LONGINT;
BEGIN
  v := 0;
  WHILE n > 0 DO v := v * 256 + U8(c, i); INC(i); DEC(n) END;
  RETURN v
END UN;

(* INDEXes *)

(* The INDEX at i, and the offset just after it *)
PROCEDURE ReadIndex(c: Cff; i: LONGINT; VAR x: Index): LONGINT;
BEGIN
  x.count := U16(c, i);
  IF x.count = 0 THEN x.offSize := 0; x.offs := i + 2; x.data := i + 2; RETURN i + 2 END;
  x.offSize := U8(c, i + 2);
  IF (x.offSize < 1) OR (x.offSize > 4) THEN c.bad := TRUE; x.count := 0; RETURN i + 3 END;
  x.offs := i + 3;
  x.data := x.offs + (x.count + 1) * x.offSize - 1;
  RETURN x.data + UN(c, x.offs + x.count * x.offSize, x.offSize)
END ReadIndex;

(* Entry k of x: d[s .. e-1] *)
PROCEDURE Entry(c: Cff; VAR x: Index; k: LONGINT; VAR s, e: LONGINT);
BEGIN
  IF (k < 0) OR (k >= x.count) THEN s := 0; e := 0; c.bad := TRUE; RETURN END;
  s := x.data + UN(c, x.offs + k * x.offSize, x.offSize);
  e := x.data + UN(c, x.offs + (k + 1) * x.offSize, x.offSize);
  IF (s < c.base) OR (e < s) OR (e > c.end) THEN s := 0; e := 0; c.bad := TRUE END
END Entry;

(* The subroutine bias for an INDEX of n *)
PROCEDURE Bias(n: LONGINT): LONGINT;
BEGIN
  IF n < 1240 THEN RETURN 107
  ELSIF n < 33900 THEN RETURN 1131
  ELSE RETURN 32768
  END
END Bias;

(* DICTs *)

(* A real operand's nibbles, from i; the offset after them *)
PROCEDURE Real(c: Cff; i: LONGINT; VAR r: LONGREAL): LONGINT;
  VAR b, e, frac: LONGINT; neg, eneg, point, inExp, done: BOOLEAN; m, s: LONGREAL;

  PROCEDURE Nibble(n: LONGINT);
  BEGIN
    IF n <= 9 THEN
      IF inExp THEN e := e * 10 + n
      ELSE m := m * 10 + n; IF point THEN INC(frac) END
      END
    ELSIF n = 0AH THEN point := TRUE
    ELSIF n = 0BH THEN inExp := TRUE
    ELSIF n = 0CH THEN inExp := TRUE; eneg := TRUE
    ELSIF n = 0EH THEN neg := TRUE
    ELSIF n = 0FH THEN done := TRUE
    END
  END Nibble;

BEGIN
  m := 0; e := 0; frac := 0;
  neg := FALSE; eneg := FALSE; point := FALSE; inExp := FALSE; done := FALSE;
  REPEAT
    b := U8(c, i); INC(i);
    Nibble(b DIV 16);
    IF ~done THEN Nibble(b MOD 16) END
  UNTIL done OR c.bad;
  IF eneg THEN e := -e END;
  e := e - frac; s := 1;
  WHILE e > 0 DO s := s * 10; DEC(e) END;
  WHILE e < 0 DO s := s / 10; INC(e) END;
  r := m * s; IF neg THEN r := -r END;
  RETURN i
END Real;

(* The operands of operator op (12 x is 1200 + x) in the DICT at
   d[s .. e-1]; FALSE if it has none *)
PROCEDURE Find(c: Cff; s, e, op: LONGINT; VAR o: Operands): BOOLEAN;
  VAR b, k: LONGINT; r: LONGREAL;
BEGIN
  o.n := 0;
  WHILE (s < e) & ~c.bad DO
    b := U8(c, s);
    IF b <= 21 THEN
      IF b = 12 THEN k := 1200 + U8(c, s + 1); INC(s, 2) ELSE k := b; INC(s) END;
      IF k = op THEN RETURN TRUE END;
      o.n := 0
    ELSE
      IF b = 28 THEN
        k := U16(c, s + 1); IF k >= 32768 THEN DEC(k, 65536) END;
        r := k; INC(s, 3)
      ELSIF b = 29 THEN
        k := UN(c, s + 1, 4); IF k >= 80000000H THEN DEC(k, 100000000H) END;
        r := k; INC(s, 5)
      ELSIF b = 30 THEN s := Real(c, s + 1, r)
      ELSIF (b >= 32) & (b <= 246) THEN r := b - 139; INC(s)
      ELSIF (b >= 247) & (b <= 250) THEN r := (b - 247) * 256 + U8(c, s + 1) + 108; INC(s, 2)
      ELSIF (b >= 251) & (b <= 254) THEN r := -(b - 251) * 256 - U8(c, s + 1) - 108; INC(s, 2)
      ELSE c.bad := TRUE; RETURN FALSE  (* 22 to 27, 31, 255: reserved *)
      END;
      IF o.n < maxStack THEN o.v[o.n] := r; INC(o.n) END
    END
  END;
  RETURN FALSE
END Find;

(* The private DICT at d[s .. e-1]'s local subroutines, into fd *)
PROCEDURE ReadPrivate(c: Cff; s, e: LONGINT; VAR fd: FD);
  VAR o: Operands; i: LONGINT;
BEGIN
  fd.subrs.count := 0; fd.bias := 0; fd.ps := s; fd.pe := e; fd.nominal := 0;
  IF Find(c, s, e, 21, o) & (o.n = 1) THEN fd.nominal := ENTIER(o.v[0]) END;
  IF Find(c, s, e, 19, o) & (o.n = 1) THEN
    i := ReadIndex(c, s + ENTIER(o.v[0]), fd.subrs);
    fd.bias := Bias(fd.subrs.count)
  END;
  NEW(fd.used, fd.subrs.count + 1);
  FOR i := 0 TO fd.subrs.count DO fd.used[i] := FALSE END
END ReadPrivate;

(* Opens the CFF table at d[off .. off+len-1] *)
PROCEDURE Open*(d: Bytes; off, len: LONGINT; VAR c: Cff;
                VAR why: ARRAY OF CHAR): BOOLEAN;
  VAR i, s, e, ts, te: LONGINT; x, fdArray: Index; o: Operands;
BEGIN
  NEW(c); c.d := d; c.base := off; c.end := off + len; c.bad := FALSE;
  c.cid := FALSE; c.fdSelect := -1; c.charset := 0;
  IF U8(c, off) # 1 THEN COPY("a CFF table not of version 1", why); RETURN FALSE END;
  i := ReadIndex(c, off + U8(c, off + 2), c.names);        (* Name *)
  IF c.names.count # 1 THEN COPY("a CFF table not of one font", why); RETURN FALSE END;
  i := ReadIndex(c, i, x);                                 (* Top DICT *)
  Entry(c, x, 0, ts, te); c.ts := ts; c.te := te;
  i := ReadIndex(c, i, c.strings);
  i := ReadIndex(c, i, c.gsubrs);
  c.gbias := Bias(c.gsubrs.count);
  NEW(c.gUsed, c.gsubrs.count + 1);
  FOR i := 0 TO c.gsubrs.count DO c.gUsed[i] := FALSE END;
  IF c.bad THEN COPY("a damaged CFF table", why); RETURN FALSE END;

  IF ~Find(c, ts, te, 17, o) OR (o.n # 1) THEN
    COPY("a CFF table without CharStrings", why); RETURN FALSE
  END;
  i := ReadIndex(c, off + ENTIER(o.v[0]), c.charStrings);
  c.numGlyphs := c.charStrings.count;
  IF Find(c, ts, te, 15, o) & (o.n = 1) THEN c.charset := ENTIER(o.v[0]) END;
  IF c.charset > 2 THEN INC(c.charset, off) END;
  c.cid := Find(c, ts, te, 1230, o);
  IF c.cid THEN
    IF ~Find(c, ts, te, 1236, o) OR (o.n # 1) THEN
      COPY("a CID-keyed CFF table without FDArray", why); RETURN FALSE
    END;
    i := ReadIndex(c, off + ENTIER(o.v[0]), fdArray);
    IF (fdArray.count < 1) OR (fdArray.count > maxFDs) THEN
      COPY("a CID-keyed CFF table with a bad FDArray", why); RETURN FALSE
    END;
    IF ~Find(c, ts, te, 1237, o) OR (o.n # 1) THEN
      COPY("a CID-keyed CFF table without FDSelect", why); RETURN FALSE
    END;
    c.fdSelect := off + ENTIER(o.v[0]);
    c.nFDs := fdArray.count; NEW(c.fd, c.nFDs);
    FOR i := 0 TO c.nFDs - 1 DO
      Entry(c, fdArray, i, s, e);
      IF Find(c, s, e, 18, o) & (o.n = 2) THEN
        ts := off + ENTIER(o.v[1]);
        ReadPrivate(c, ts, ts + ENTIER(o.v[0]), c.fd[i])
      ELSE ReadPrivate(c, 0, 0, c.fd[i])
      END;
      c.fd[i].fs := s; c.fd[i].fe := e
    END
  ELSE
    c.nFDs := 1; NEW(c.fd, 1);
    IF Find(c, ts, te, 18, o) & (o.n = 2) THEN
      s := off + ENTIER(o.v[1]);
      ReadPrivate(c, s, s + ENTIER(o.v[0]), c.fd[0])
    ELSE ReadPrivate(c, 0, 0, c.fd[0])
    END
  END;
  IF c.bad THEN COPY("a damaged CFF table", why); RETURN FALSE END;
  RETURN TRUE
END Open;

(* Glyph names *)

(* String sid *)
PROCEDURE String*(c: Cff; sid: LONGINT; VAR s: ARRAY OF CHAR);
  VAR a, b, k: LONGINT;
BEGIN
  IF (sid >= 0) & (sid < nStd) THEN COPY(std[sid], s)
  ELSE
    Entry(c, c.strings, sid - nStd, a, b);
    k := 0;
    WHILE (a < b) & (k < LEN(s) - 1) DO s[k] := c.d[a]; INC(a); INC(k) END;
    s[k] := 0X
  END
END String;

(* The font's name, from the Name INDEX, cut to fit s; "" if it is
   empty or begins with 0, which marks a deleted font (5176, 7) *)
PROCEDURE FontName*(c: Cff; VAR s: ARRAY OF CHAR);
  VAR a, b, k: LONGINT;
BEGIN
  Entry(c, c.names, 0, a, b);
  k := 0;
  IF (a < b) & (c.d[a] # 0X) THEN
    WHILE (a < b) & (k < LEN(s) - 1) DO s[k] := c.d[a]; INC(a); INC(k) END
  END;
  s[k] := 0X
END FontName;

(* Glyph g's SID (its CID, if the font is CID-keyed), or -1 *)
PROCEDURE Sid(c: Cff; g: LONGINT): LONGINT;
  VAR fmt, i, k, first, nLeft: LONGINT;
BEGIN
  IF (g < 0) OR (g >= c.numGlyphs) THEN RETURN -1
  ELSIF g = 0 THEN RETURN 0
  ELSIF c.charset = 0 THEN  (* ISOAdobe: SIDs 0 to 228 in order *)
    IF g <= 228 THEN RETURN g ELSE RETURN -1 END
  ELSIF c.charset <= 2 THEN RETURN -1  (* Expert's: not in OpenType *)
  END;
  fmt := U8(c, c.charset); i := c.charset + 1;
  IF fmt = 0 THEN RETURN U16(c, i + 2 * (g - 1))
  ELSIF (fmt = 1) OR (fmt = 2) THEN
    k := 1;
    WHILE (k < c.numGlyphs) & ~c.bad DO
      first := U16(c, i);
      IF fmt = 1 THEN nLeft := U8(c, i + 2); INC(i, 3)
      ELSE nLeft := U16(c, i + 2); INC(i, 4)
      END;
      IF g <= k + nLeft THEN RETURN first + g - k END;
      INC(k, nLeft + 1)
    END
  ELSE c.bad := TRUE
  END;
  RETURN -1
END Sid;

(* Glyph g's name, "" if it has none (as in a CID-keyed font) *)
PROCEDURE GlyphName*(c: Cff; g: LONGINT; VAR s: ARRAY OF CHAR);
  VAR sid: LONGINT;
BEGIN
  sid := Sid(c, g);
  IF c.cid OR (sid < 0) THEN s[0] := 0X ELSE String(c, sid, s) END
END GlyphName;

(* Glyph g's CID, as the charset gives it, in a CID-keyed font; -1 if
   the font is not CID-keyed or g is not one of its glyphs *)
PROCEDURE Cid*(c: Cff; g: LONGINT): LONGINT;
BEGIN
  IF ~c.cid THEN RETURN -1 END;
  RETURN Sid(c, g)
END Cid;

(* The glyph whose SID is sid, or -1 *)
PROCEDURE GlyphBySid(c: Cff; sid: LONGINT): LONGINT;
  VAR g: LONGINT;
BEGIN
  IF c.cid THEN RETURN -1 END;
  FOR g := 0 TO c.numGlyphs - 1 DO
    IF Sid(c, g) = sid THEN RETURN g END
  END;
  RETURN -1
END GlyphBySid;

(* Glyph g's font DICT *)
PROCEDURE FDOf(c: Cff; g: LONGINT): LONGINT;
  VAR fmt, n, i, r: LONGINT;
BEGIN
  IF ~c.cid THEN RETURN 0 END;
  fmt := U8(c, c.fdSelect);
  r := 0;
  IF fmt = 0 THEN r := U8(c, c.fdSelect + 1 + g)
  ELSIF fmt = 3 THEN
    n := U16(c, c.fdSelect + 1);
    i := 0;
    WHILE (i < n) & (U16(c, c.fdSelect + 3 + 3 * (i + 1)) <= g) & ~c.bad DO INC(i) END;
    r := U8(c, c.fdSelect + 3 + 3 * i + 2)
  ELSE c.bad := TRUE
  END;
  IF (r < 0) OR (r >= c.nFDs) THEN c.bad := TRUE; r := 0 END;
  RETURN r
END FDOf;

(* Running charstrings *)

PROCEDURE Include(VAR bb: Bounds; x, y: LONGREAL);
BEGIN
  IF bb.empty THEN bb.x0 := x; bb.x1 := x; bb.y0 := y; bb.y1 := y; bb.empty := FALSE
  ELSE
    IF x < bb.x0 THEN bb.x0 := x END; IF x > bb.x1 THEN bb.x1 := x END;
    IF y < bb.y0 THEN bb.y0 := y END; IF y > bb.y1 THEN bb.y1 := y END
  END
END Include;

(* The value at t of the cubic with coordinates p0 .. p3 *)
PROCEDURE At(p0, p1, p2, p3, t: LONGREAL): LONGREAL;
  VAR u: LONGREAL;
BEGIN
  u := 1 - t;
  RETURN u * u * u * p0 + 3 * u * u * t * p1 + 3 * u * t * t * p2 + t * t * t * p3
END At;

(* The extrema inside the cubic of the coordinates p0 .. p3: t[0 .. n-1] *)
PROCEDURE Extrema(p0, p1, p2, p3: LONGREAL; VAR t: ARRAY OF LONGREAL; VAR n: LONGINT);
  VAR a, b, cc, disc, r, q: LONGREAL;

  PROCEDURE Add(x: LONGREAL);
  BEGIN IF (x > 0) & (x < 1) THEN t[n] := x; INC(n) END
  END Add;

  PROCEDURE Sqrt(x: LONGREAL): LONGREAL;
    VAR g, h: LONGREAL; i: INTEGER;
  BEGIN
    IF x <= 0 THEN RETURN 0 END;
    g := x; IF g < 1 THEN g := 1 END;
    FOR i := 1 TO 200 DO
      h := (g + x / g) / 2;
      IF h >= g THEN i := 200 ELSE g := h END
    END;
    RETURN g
  END Sqrt;

BEGIN
  n := 0;
  (* the derivative over 3: a t^2 + b t + cc *)
  a := -p0 + 3 * p1 - 3 * p2 + p3;
  b := 2 * (p0 - 2 * p1 + p2);
  cc := p1 - p0;
  IF ABS(a) < 1.0D-12 THEN
    IF b # 0 THEN Add(-cc / b) END
  ELSE
    disc := b * b - 4 * a * cc;
    IF disc >= 0 THEN
      r := Sqrt(disc);
      (* the stable form, which cancels nothing *)
      IF b >= 0 THEN q := -(b + r) / 2 ELSE q := -(b - r) / 2 END;
      IF q # 0 THEN Add(q / a); Add(cc / q)
      ELSE Add(0)  (* b and r both 0, so cc too: no extremum *)
      END
    END
  END
END Extrema;

(* The contour's first drawing: its start is a point of the outline *)
PROCEDURE Draw(VAR s: State);
BEGIN
  IF ~s.drawn THEN Include(s.bb, s.x + s.dx, s.y + s.dy); s.drawn := TRUE END
END Draw;

PROCEDURE Line(VAR s: State; dx, dy: LONGREAL);
BEGIN
  Draw(s);
  s.x := s.x + dx; s.y := s.y + dy;
  Include(s.bb, s.x + s.dx, s.y + s.dy)
END Line;

PROCEDURE Curve(VAR s: State; dxa, dya, dxb, dyb, dxc, dyc: LONGREAL);
  VAR x0, y0, x1, y1, x2, y2, x3, y3: LONGREAL; t: ARRAY 2 OF LONGREAL;
    n, i: LONGINT;
BEGIN
  Draw(s);
  x0 := s.x + s.dx; y0 := s.y + s.dy;
  x1 := x0 + dxa; y1 := y0 + dya;
  x2 := x1 + dxb; y2 := y1 + dyb;
  x3 := x2 + dxc; y3 := y2 + dyc;
  Include(s.bb, x3, y3);
  Extrema(x0, x1, x2, x3, t, n);
  FOR i := 0 TO n - 1 DO Include(s.bb, At(x0, x1, x2, x3, t[i]), At(y0, y1, y2, y3, t[i])) END;
  Extrema(y0, y1, y2, y3, t, n);
  FOR i := 0 TO n - 1 DO Include(s.bb, At(x0, x1, x2, x3, t[i]), At(y0, y1, y2, y3, t[i])) END;
  s.x := x3 - s.dx; s.y := y3 - s.dy
END Curve;

PROCEDURE MoveTo(VAR s: State; dx, dy: LONGREAL);
BEGIN s.x := s.x + dx; s.y := s.y + dy; s.drawn := FALSE
END MoveTo;

PROCEDURE ^ Run(c: Cff; g: LONGINT; VAR s: State): BOOLEAN;

(* Runs d[p .. e-1]: 0 at return or its end, 1 at endchar, -1 at an
   error *)
PROCEDURE Exec(c: Cff; p, e: LONGINT; depth: INTEGER; VAR s: State): INTEGER;
  VAR b, op, k, i, n, nb, sub, a, z: LONGINT; v, w, sx, sy, dx, dy: LONGREAL;
    horiz: BOOLEAN; r: INTEGER;

  PROCEDURE Push(v: LONGREAL): BOOLEAN;
  BEGIN
    IF s.sp >= maxStack THEN RETURN FALSE END;
    s.st[s.sp] := v; INC(s.sp); RETURN TRUE
  END Push;

  (* The first stack-clearing operator's extra first argument, the
     glyph's width, when the count is odd for even (or the like) *)
  PROCEDURE Width(extra: BOOLEAN);
    VAR i: LONGINT;
  BEGIN
    IF ~s.widthDone & extra & (s.sp > 0) THEN
      FOR i := 1 TO s.sp - 1 DO s.st[i - 1] := s.st[i] END;
      DEC(s.sp)
    END;
    s.widthDone := TRUE
  END Width;

  PROCEDURE Stems;
  BEGIN
    Width(ODD(s.sp));
    INC(s.nStems, s.sp DIV 2); s.sp := 0
  END Stems;

BEGIN
  IF depth > maxDepth THEN RETURN -1 END;
  WHILE p < e DO
    b := U8(c, p); INC(p);
    IF c.bad THEN RETURN -1 END;
    IF b >= 32 THEN
      IF b <= 246 THEN v := b - 139
      ELSIF b <= 250 THEN v := (b - 247) * 256 + U8(c, p) + 108; INC(p)
      ELSIF b <= 254 THEN v := -(b - 251) * 256 - U8(c, p) - 108; INC(p)
      ELSE
        k := UN(c, p, 4); IF k >= 80000000H THEN DEC(k, 100000000H) END;
        v := k / 65536.0; INC(p, 4)
      END;
      IF ~Push(v) THEN RETURN -1 END
    ELSIF b = 28 THEN
      k := U16(c, p); IF k >= 32768 THEN DEC(k, 65536) END;
      INC(p, 2);
      IF ~Push(k) THEN RETURN -1 END
    ELSE
      op := b;
      IF b = 12 THEN op := 1200 + U8(c, p); INC(p) END;
      n := s.sp;
      CASE op OF
      | 1, 3, 18, 23: Stems                      (* hstem vstem hstemhm vstemhm *)
      | 19, 20:                                  (* hintmask cntrmask *)
        Stems;
        INC(p, (s.nStems + 7) DIV 8)
      | 21:                                      (* rmoveto *)
        Width(n > 2);
        IF s.sp < 2 THEN RETURN -1 END;
        MoveTo(s, s.st[0], s.st[1]); s.sp := 0
      | 22:                                      (* hmoveto *)
        Width(n > 1);
        IF s.sp < 1 THEN RETURN -1 END;
        MoveTo(s, s.st[0], 0); s.sp := 0
      | 4:                                       (* vmoveto *)
        Width(n > 1);
        IF s.sp < 1 THEN RETURN -1 END;
        MoveTo(s, 0, s.st[0]); s.sp := 0
      | 5:                                       (* rlineto *)
        i := 0;
        WHILE i + 1 < n DO Line(s, s.st[i], s.st[i + 1]); INC(i, 2) END;
        s.sp := 0
      | 6, 7:                                    (* hlineto vlineto *)
        horiz := op = 6;
        FOR i := 0 TO n - 1 DO
          IF horiz THEN Line(s, s.st[i], 0) ELSE Line(s, 0, s.st[i]) END;
          horiz := ~horiz
        END;
        s.sp := 0
      | 8:                                       (* rrcurveto *)
        i := 0;
        WHILE i + 5 < n DO
          Curve(s, s.st[i], s.st[i + 1], s.st[i + 2], s.st[i + 3], s.st[i + 4], s.st[i + 5]);
          INC(i, 6)
        END;
        s.sp := 0
      | 24:                                      (* rcurveline *)
        i := 0;
        WHILE n - i >= 8 DO
          Curve(s, s.st[i], s.st[i + 1], s.st[i + 2], s.st[i + 3], s.st[i + 4], s.st[i + 5]);
          INC(i, 6)
        END;
        IF i + 1 < n THEN Line(s, s.st[i], s.st[i + 1]) END;
        s.sp := 0
      | 25:                                      (* rlinecurve *)
        i := 0;
        WHILE n - i >= 8 DO Line(s, s.st[i], s.st[i + 1]); INC(i, 2) END;
        IF i + 5 < n THEN
          Curve(s, s.st[i], s.st[i + 1], s.st[i + 2], s.st[i + 3], s.st[i + 4], s.st[i + 5])
        END;
        s.sp := 0
      | 26:                                      (* vvcurveto *)
        i := 0; dx := 0;
        IF ODD(n) THEN dx := s.st[0]; i := 1 END;
        WHILE i + 3 < n DO
          Curve(s, dx, s.st[i], s.st[i + 1], s.st[i + 2], 0, s.st[i + 3]);
          dx := 0; INC(i, 4)
        END;
        s.sp := 0
      | 27:                                      (* hhcurveto *)
        i := 0; dy := 0;
        IF ODD(n) THEN dy := s.st[0]; i := 1 END;
        WHILE i + 3 < n DO
          Curve(s, s.st[i], dy, s.st[i + 1], s.st[i + 2], s.st[i + 3], 0);
          dy := 0; INC(i, 4)
        END;
        s.sp := 0
      | 30, 31:                                  (* vhcurveto hvcurveto *)
        horiz := op = 31; i := 0;
        WHILE i + 3 < n DO
          IF n - i = 5 THEN w := s.st[i + 4] ELSE w := 0 END;
          IF horiz THEN
            Curve(s, s.st[i], 0, s.st[i + 1], s.st[i + 2], w, s.st[i + 3])
          ELSE
            Curve(s, 0, s.st[i], s.st[i + 1], s.st[i + 2], s.st[i + 3], w)
          END;
          horiz := ~horiz; INC(i, 4)
        END;
        s.sp := 0
      | 10, 29:                                  (* callsubr callgsubr *)
        IF s.sp < 1 THEN RETURN -1 END;
        DEC(s.sp);
        IF op = 10 THEN
          sub := ENTIER(s.st[s.sp]) + c.fd[s.fd].bias;
          IF (sub < 0) OR (sub >= c.fd[s.fd].subrs.count) THEN RETURN -1 END;
          IF s.mark THEN c.fd[s.fd].used[sub] := TRUE END;
          Entry(c, c.fd[s.fd].subrs, sub, a, z)
        ELSE
          sub := ENTIER(s.st[s.sp]) + c.gbias;
          IF (sub < 0) OR (sub >= c.gsubrs.count) THEN RETURN -1 END;
          IF s.mark THEN c.gUsed[sub] := TRUE END;
          Entry(c, c.gsubrs, sub, a, z)
        END;
        r := Exec(c, a, z, depth + 1, s);
        IF r # 0 THEN RETURN r END
      | 11: RETURN 0                             (* return *)
      | 14:                                      (* endchar *)
        Width((n = 1) OR (n = 5));
        IF s.sp >= 4 THEN                        (* seac *)
          sx := s.dx; sy := s.dy;
          s.base := GlyphBySid(c, stdEnc[ENTIER(s.st[2]) MOD 256]);
          s.accent := GlyphBySid(c, stdEnc[ENTIER(s.st[3]) MOD 256]);
          dx := s.st[0]; dy := s.st[1];
          IF (s.base < 0) OR (s.accent < 0) THEN RETURN -1 END;
          a := s.base; z := s.accent;
          s.dx := sx; s.dy := sy;
          IF ~Run(c, a, s) THEN RETURN -1 END;
          s.dx := sx + dx; s.dy := sy + dy;
          IF ~Run(c, z, s) THEN RETURN -1 END;
          s.base := a; s.accent := z
        END;
        RETURN 1
      | 1200: s.sp := 0                          (* dotsection *)
      | 1203, 1204:                              (* and or *)
        IF s.sp < 2 THEN RETURN -1 END;
        DEC(s.sp);
        IF op = 1203 THEN
          IF (s.st[s.sp - 1] # 0) & (s.st[s.sp] # 0) THEN s.st[s.sp - 1] := 1 ELSE s.st[s.sp - 1] := 0 END
        ELSE
          IF (s.st[s.sp - 1] # 0) OR (s.st[s.sp] # 0) THEN s.st[s.sp - 1] := 1 ELSE s.st[s.sp - 1] := 0 END
        END
      | 1205:                                    (* not *)
        IF s.sp < 1 THEN RETURN -1 END;
        IF s.st[s.sp - 1] = 0 THEN s.st[s.sp - 1] := 1 ELSE s.st[s.sp - 1] := 0 END
      | 1209:                                    (* abs *)
        IF s.sp < 1 THEN RETURN -1 END;
        s.st[s.sp - 1] := ABS(s.st[s.sp - 1])
      | 1210, 1211, 1212, 1224, 1215:            (* add sub div mul eq *)
        IF s.sp < 2 THEN RETURN -1 END;
        DEC(s.sp); v := s.st[s.sp - 1]; w := s.st[s.sp];
        IF op = 1210 THEN v := v + w
        ELSIF op = 1211 THEN v := v - w
        ELSIF op = 1212 THEN IF w = 0 THEN RETURN -1 END; v := v / w
        ELSIF op = 1224 THEN v := v * w
        ELSIF v = w THEN v := 1
        ELSE v := 0
        END;
        s.st[s.sp - 1] := v
      | 1214:                                    (* neg *)
        IF s.sp < 1 THEN RETURN -1 END;
        s.st[s.sp - 1] := -s.st[s.sp - 1]
      | 1218:                                    (* drop *)
        IF s.sp < 1 THEN RETURN -1 END;
        DEC(s.sp)
      | 1220:                                    (* put *)
        IF s.sp < 2 THEN RETURN -1 END;
        k := ENTIER(s.st[s.sp - 1]);
        IF (k < 0) OR (k >= 32) THEN RETURN -1 END;
        s.trans[k] := s.st[s.sp - 2]; DEC(s.sp, 2)
      | 1221:                                    (* get *)
        IF s.sp < 1 THEN RETURN -1 END;
        k := ENTIER(s.st[s.sp - 1]);
        IF (k < 0) OR (k >= 32) THEN RETURN -1 END;
        s.st[s.sp - 1] := s.trans[k]
      | 1222:                                    (* ifelse *)
        IF s.sp < 4 THEN RETURN -1 END;
        IF s.st[s.sp - 2] > s.st[s.sp - 1] THEN s.st[s.sp - 4] := s.st[s.sp - 3] END;
        DEC(s.sp, 3)
      | 1223:                                    (* random *)
        IF ~Push(0.5) THEN RETURN -1 END
      | 1226:                                    (* sqrt *)
        IF (s.sp < 1) OR (s.st[s.sp - 1] < 0) THEN RETURN -1 END;
        v := s.st[s.sp - 1]; w := v; IF w < 1 THEN w := 1 END;
        FOR i := 1 TO 100 DO w := (w + v / w) / 2 END;
        s.st[s.sp - 1] := w
      | 1227:                                    (* dup *)
        IF (s.sp < 1) OR ~Push(s.st[s.sp - 1]) THEN RETURN -1 END
      | 1228:                                    (* exch *)
        IF s.sp < 2 THEN RETURN -1 END;
        v := s.st[s.sp - 1]; s.st[s.sp - 1] := s.st[s.sp - 2]; s.st[s.sp - 2] := v
      | 1229:                                    (* index *)
        IF s.sp < 1 THEN RETURN -1 END;
        k := ENTIER(s.st[s.sp - 1]); IF k < 0 THEN k := 0 END;
        IF k > s.sp - 2 THEN RETURN -1 END;
        s.st[s.sp - 1] := s.st[s.sp - 2 - k]
      | 1230:                                    (* roll *)
        IF s.sp < 2 THEN RETURN -1 END;
        nb := ENTIER(s.st[s.sp - 2]); k := ENTIER(s.st[s.sp - 1]); DEC(s.sp, 2);
        IF (nb < 0) OR (nb > s.sp) THEN RETURN -1 END;
        IF nb > 0 THEN
          k := k MOD nb;
          WHILE k > 0 DO
            v := s.st[s.sp - 1];
            FOR i := s.sp - 1 TO s.sp - nb + 1 BY -1 DO s.st[i] := s.st[i - 1] END;
            s.st[s.sp - nb] := v; DEC(k)
          END
        END
      | 1234:                                    (* hflex *)
        IF n < 7 THEN RETURN -1 END;
        Curve(s, s.st[0], 0, s.st[1], s.st[2], s.st[3], 0);
        Curve(s, s.st[4], 0, s.st[5], -s.st[2], s.st[6], 0);
        s.sp := 0
      | 1235:                                    (* flex *)
        IF n < 13 THEN RETURN -1 END;
        Curve(s, s.st[0], s.st[1], s.st[2], s.st[3], s.st[4], s.st[5]);
        Curve(s, s.st[6], s.st[7], s.st[8], s.st[9], s.st[10], s.st[11]);
        s.sp := 0
      | 1236:                                    (* hflex1 *)
        IF n < 9 THEN RETURN -1 END;
        Curve(s, s.st[0], s.st[1], s.st[2], s.st[3], s.st[4], 0);
        Curve(s, s.st[5], 0, s.st[6], s.st[7], s.st[8], -(s.st[1] + s.st[3] + s.st[7]));
        s.sp := 0
      | 1237:                                    (* flex1 *)
        IF n < 11 THEN RETURN -1 END;
        dx := 0; dy := 0;
        FOR i := 0 TO 4 DO dx := dx + s.st[2 * i]; dy := dy + s.st[2 * i + 1] END;
        IF ABS(dx) > ABS(dy) THEN dx := s.st[10]; dy := -dy ELSE dx := -dx; dy := s.st[10] END;
        Curve(s, s.st[0], s.st[1], s.st[2], s.st[3], s.st[4], s.st[5]);
        Curve(s, s.st[6], s.st[7], s.st[8], s.st[9], dx, dy);
        s.sp := 0
      ELSE RETURN -1
      END
    END
  END;
  RETURN 0
END Exec;

(* Runs glyph g's charstring into s, from the origin s.dx, s.dy *)
PROCEDURE Run(c: Cff; g: LONGINT; VAR s: State): BOOLEAN;
  VAR a, z: LONGINT; fd: LONGINT;
BEGIN
  IF (g < 0) OR (g >= c.numGlyphs) THEN RETURN FALSE END;
  fd := s.fd;
  s.fd := FDOf(c, g);
  s.sp := 0; s.x := 0; s.y := 0; s.nStems := 0;
  s.widthDone := FALSE; s.drawn := FALSE;
  Entry(c, c.charStrings, g, a, z);
  IF c.bad OR (Exec(c, a, z, 0, s) < 0) THEN RETURN FALSE END;
  s.fd := fd;
  RETURN TRUE
END Run;

PROCEDURE Start(VAR s: State; mark: BOOLEAN);
BEGIN
  s.bb.empty := TRUE; s.dx := 0; s.dy := 0; s.fd := 0;
  s.mark := mark; s.base := -1; s.accent := -1
END Start;

(* Glyph g's bounding box, all 0 if it is empty; FALSE if its
   charstring cannot be run *)
PROCEDURE Box*(c: Cff; g: LONGINT; VAR x0, y0, x1, y1: LONGREAL): BOOLEAN;
  VAR s: State;
BEGIN
  x0 := 0; y0 := 0; x1 := 0; y1 := 0;
  Start(s, FALSE);
  IF ~Run(c, g, s) THEN RETURN FALSE END;
  IF ~s.bb.empty THEN x0 := s.bb.x0; y0 := s.bb.y0; x1 := s.bb.x1; y1 := s.bb.y1 END;
  RETURN TRUE
END Box;

(* Marks in gUsed and Used the subroutines that glyph g uses, and gives
   its seac components, base and accent, which a subset must keep too,
   or -1; FALSE if its charstring cannot be run *)
PROCEDURE Mark*(c: Cff; g: LONGINT; VAR base, accent: LONGINT): BOOLEAN;
  VAR s: State; ok: BOOLEAN;
BEGIN
  Start(s, TRUE);
  ok := Run(c, g, s);
  base := s.base; accent := s.accent;
  RETURN ok
END Mark;

(* The local subroutines that Mark found used, of font DICT i *)
PROCEDURE LocalUsed*(c: Cff; i: LONGINT): Used;
BEGIN RETURN c.fd[i].used
END LocalUsed;

(* Subsets *)

PROCEDURE InitBuf(VAR w: Buf);
BEGIN NEW(w.b, 1024); w.n := 0
END InitBuf;

PROCEDURE Put(VAR w: Buf; v: LONGINT);
  VAR b: Bytes; i: LONGINT;
BEGIN
  IF w.n = LEN(w.b^) THEN
    NEW(b, 2 * LEN(w.b^));
    FOR i := 0 TO w.n - 1 DO b[i] := w.b[i] END;
    w.b := b
  END;
  w.b[w.n] := CHR(v MOD 256); INC(w.n)
END Put;

(* v in n bytes, the high first *)
PROCEDURE PutN(VAR w: Buf; v, n: LONGINT);
BEGIN
  WHILE n > 0 DO DEC(n); Put(w, ASH(v, -8 * n)) END
END PutN;

(* d[s .. e-1] *)
PROCEDURE PutBytes(VAR w: Buf; d: Bytes; s, e: LONGINT);
BEGIN
  WHILE s < e DO Put(w, ORD(d[s])); INC(s) END
END PutBytes;

PROCEDURE PutString(VAR w: Buf; s: ARRAY OF CHAR);
  VAR i: LONGINT;
BEGIN
  i := 0;
  WHILE (i < LEN(s)) & (s[i] # 0X) DO Put(w, ORD(s[i])); INC(i) END
END PutString;

(* A DICT's integer operand, always in five bytes, so that a DICT's
   size does not depend on the offsets it holds, and a subset can be
   laid out before they are known *)
PROCEDURE PutInt(VAR w: Buf; v: LONGINT);
BEGIN Put(w, 29); PutN(w, v, 4)
END PutInt;

PROCEDURE PutOp(VAR w: Buf; op: LONGINT);
BEGIN
  IF op >= 1200 THEN Put(w, 12); Put(w, op - 1200) ELSE Put(w, op) END
END PutOp;

(* Steps s past the next item of the DICT that ends at e, its operands
   and its operator op; FALSE at its end, or if it is damaged *)
PROCEDURE NextItem(c: Cff; VAR s: LONGINT; e: LONGINT; VAR op: LONGINT): BOOLEAN;
  VAR b: LONGINT;
BEGIN
  LOOP
    IF (s >= e) OR c.bad THEN RETURN FALSE END;
    b := U8(c, s);
    IF b <= 21 THEN
      IF b = 12 THEN op := 1200 + U8(c, s + 1); INC(s, 2) ELSE op := b; INC(s) END;
      RETURN ~c.bad
    ELSIF b = 28 THEN INC(s, 3)
    ELSIF b = 29 THEN INC(s, 5)
    ELSIF b = 30 THEN
      INC(s);
      WHILE (U8(c, s) DIV 16 # 15) & (U8(c, s) MOD 16 # 15) & ~c.bad DO INC(s) END;
      INC(s)
    ELSIF (b >= 32) & (b <= 246) THEN INC(s)
    ELSIF (b >= 247) & (b <= 254) THEN INC(s, 2)
    ELSE c.bad := TRUE; RETURN FALSE
    END
  END
END NextItem;

(* The DICT at d[s .. e-1], of the kind given, but for the items that
   hold offsets, which the subset writes again, and the font's unique
   ids, which name the whole font, not a subset of it *)
PROCEDURE CopyDict(c: Cff; s, e, kind: LONGINT; VAR w: Buf);
  VAR t, op: LONGINT; drop: BOOLEAN;
BEGIN
  t := s;
  WHILE NextItem(c, s, e, op) DO
    CASE kind OF
      topDict:
        drop := (op = 13) OR (op = 14) OR (op = 15) OR (op = 16) OR
          (op = 17) OR (op = 18) OR (op = 1220) OR (op = 1234) OR
          (op = 1236) OR (op = 1237)
    | fontDict: drop := op = 18
    | privateDict: drop := op = 19
    END;
    IF ~drop THEN PutBytes(w, c.d, t, s) END;
    t := s
  END
END CopyDict;

(* An INDEX of n entries, entry k data.b[offs[k] .. offs[k+1]-1] *)
PROCEDURE PutIndex(VAR w: Buf; n: LONGINT; VAR data: Buf; offs: Offs);
  VAR size, k: LONGINT;
BEGIN
  PutN(w, n, 2);
  IF n > 0 THEN
    size := 1;
    WHILE (size < 4) & (data.n + 1 >= ASH(1, 8 * size)) DO INC(size) END;
    Put(w, size);
    FOR k := 0 TO n DO PutN(w, offs[k] + 1, size) END;
    PutBytes(w, data.b, 0, data.n)
  END
END PutIndex;

(* An INDEX of one entry, x *)
PROCEDURE PutIndex1(VAR w: Buf; VAR x: Buf);
  VAR offs: Offs;
BEGIN
  NEW(offs, 2); offs[0] := 0; offs[1] := x.n;
  PutIndex(w, 1, x, offs)
END PutIndex1;

(* x's entries, each not kept (keep[k] is FALSE) made the one byte
   stub *)
PROCEDURE SubsetIndex(c: Cff; VAR x: Index; keep: Used; stub: LONGINT;
                      VAR w: Buf);
  VAR data: Buf; offs: Offs; k, s, e: LONGINT;
BEGIN
  InitBuf(data); NEW(offs, x.count + 1);
  FOR k := 0 TO x.count - 1 DO
    offs[k] := data.n;
    IF keep[k] THEN Entry(c, x, k, s, e); PutBytes(data, c.d, s, e)
    ELSE Put(data, stub)
    END
  END;
  offs[x.count] := data.n;
  PutIndex(w, x.count, data, offs)
END SubsetIndex;

(* The charstrings, each not run (run[g] is FALSE) made endchar: of
   width widths[g], if it is kept and widths are given, so that a glyph
   that cannot be run, which is shown as nothing, still advances as
   its hmtx width says, as text was set by it; else the default *)
PROCEDURE Charstrings(c: Cff; keep, run: Used; widths: Widths; VAR w: Buf);
  VAR data: Buf; offs: Offs; g, s, e, v: LONGINT;
BEGIN
  InitBuf(data); NEW(offs, c.charStrings.count + 1);
  FOR g := 0 TO c.charStrings.count - 1 DO
    offs[g] := data.n;
    IF run[g] THEN Entry(c, c.charStrings, g, s, e); PutBytes(data, c.d, s, e)
    ELSIF keep[g] & (widths # NIL) & (g < LEN(widths^)) THEN
      (* the width less nominalWidthX, as a 16-bit number (28), which
         a charstring reads as a DICT does *)
      v := widths[g] - c.fd[FDOf(c, g)].nominal;
      Put(data, 28); PutN(data, v MOD 10000H, 2); Put(data, 0EH)
    ELSE Put(data, 0EH)
    END
  END;
  offs[c.charStrings.count] := data.n;
  PutIndex(w, c.charStrings.count, data, offs)
END Charstrings;

(* The SID of the name s: a standard string's, one of the font's, or a
   new one, added to new, whose SIDs follow the font's *)
PROCEDURE SidOf(c: Cff; s: ARRAY OF CHAR; VAR new: Names;
                VAR nNew: LONGINT): LONGINT;
  VAR k: LONGINT; t: ARRAY 256 OF CHAR; n: Names;
BEGIN
  FOR k := 0 TO nStd - 1 DO
    IF std[k] = s THEN RETURN k END
  END;
  FOR k := 0 TO c.strings.count - 1 DO
    String(c, nStd + k, t);
    IF t = s THEN RETURN nStd + k END
  END;
  FOR k := 0 TO nNew - 1 DO
    IF new[k]^ = s THEN RETURN nStd + c.strings.count + k END
  END;
  IF nNew = LEN(new^) THEN
    NEW(n, 2 * nNew);
    FOR k := 0 TO nNew - 1 DO n[k] := new[k] END;
    new := n
  END;
  k := 0;
  WHILE (k < LEN(s)) & (s[k] # 0X) DO INC(k) END;
  NEW(new[nNew], k + 1); COPY(s, new[nNew]^); INC(nNew);
  RETURN nStd + c.strings.count + nNew - 1
END SidOf;

(* The length of the charset at c.charset (an offset) *)
PROCEDURE CharsetLen(c: Cff): LONGINT;
  VAR fmt, i, k: LONGINT;
BEGIN
  fmt := U8(c, c.charset);
  IF fmt = 0 THEN RETURN 1 + 2 * (c.numGlyphs - 1) END;
  k := 1; i := c.charset + 1;
  WHILE (k < c.numGlyphs) & ~c.bad DO
    IF fmt = 1 THEN INC(k, U8(c, i + 2) + 1); INC(i, 3)
    ELSE INC(k, U16(c, i + 2) + 1); INC(i, 4)
    END
  END;
  RETURN i - c.charset
END CharsetLen;

(* The length of the FDSelect at c.fdSelect *)
PROCEDURE FDSelectLen(c: Cff): LONGINT;
  VAR fmt: LONGINT;
BEGIN
  fmt := U8(c, c.fdSelect);
  IF fmt = 0 THEN RETURN 1 + c.numGlyphs
  ELSIF fmt = 3 THEN RETURN 5 + 3 * U16(c, c.fdSelect + 1)
  ELSE c.bad := TRUE; RETURN 0
  END
END FDSelectLen;

(* A subset of the font, as a CFF table in out[0 .. len-1], named
   name. Glyph g's charstring is kept if keep[g], as are .notdef's and
   the seac components' of each kept; every other becomes endchar, so
   the glyph ids are the font's, and a subroutine that no kept glyph
   calls becomes return. A kept glyph that cannot be run becomes
   endchar too, the glyph with no ink that OpenType's Box makes of it,
   so that no reader of the subset meets the damage, of width
   widths[g] if widths is not NIL (Charstrings). keep is changed
   so. A name-keyed font stays so; names, if not NIL, renames each
   kept glyph g whose names[g] is not NIL, but for a seac's
   components, which seac finds by their Standard Encoding names. A
   CID-keyed font stays so, with each glyph's CID made its id, which
   is what PDF's text gives. The top DICT's other items, the strings
   and the private DICTs are the font's. *)
PROCEDURE Subset*(c: Cff; keep: Used; name: ARRAY OF CHAR; names: Names;
                  widths: Widths; VAR out: Bytes; VAR len: LONGINT;
                  VAR why: ARRAY OF CHAR): BOOLEAN;
  VAR g, b, a, i, k, n, s, e, nNew, sid, pos,
      csPos, charsetPos, fdSelPos, fdArrPos: LONGINT;
    new: Names; offs, privPos, privLen, privAt: Offs; comp, run: Used;
    nameIdx, strIdx, gsubrs, charset, fdSel, cs, top, topIdx, fdArr,
      privs, w, data: Buf;

  (* the top DICT, at the offsets found *)
  PROCEDURE Top;
    VAR t: Buf;
  BEGIN
    InitBuf(t); CopyDict(c, c.ts, c.te, topDict, t);
    IF c.cid THEN PutInt(t, n); PutOp(t, 1234) END;
    IF charset.n > 0 THEN PutInt(t, charsetPos); PutOp(t, 15)
    ELSIF c.charset > 0 THEN PutInt(t, c.charset); PutOp(t, 15)
    END;
    PutInt(t, csPos); PutOp(t, 17);
    IF c.cid THEN
      PutInt(t, fdArrPos); PutOp(t, 1236);
      PutInt(t, fdSelPos); PutOp(t, 1237)
    ELSE PutInt(t, privLen[0]); PutInt(t, privPos[0]); PutOp(t, 18)
    END;
    InitBuf(topIdx); PutIndex1(topIdx, t)
  END Top;

  (* the font DICTs of a CID-keyed font *)
  PROCEDURE FDArray;
    VAR d: Buf; o: Offs; i: LONGINT;
  BEGIN
    InitBuf(d); NEW(o, c.nFDs + 1);
    FOR i := 0 TO c.nFDs - 1 DO
      o[i] := d.n;
      CopyDict(c, c.fd[i].fs, c.fd[i].fe, fontDict, d);
      PutInt(d, privLen[i]); PutInt(d, privPos[i]); PutOp(d, 18)
    END;
    o[c.nFDs] := d.n;
    InitBuf(fdArr); PutIndex(fdArr, c.nFDs, d, o)
  END FDArray;

BEGIN
  n := c.numGlyphs;
  IF c.bad THEN COPY("a damaged CFF table", why); RETURN FALSE END;
  IF LEN(keep^) < n THEN COPY("fewer glyphs to keep than the font has", why); RETURN FALSE END;

  (* the glyphs and subroutines used *)
  FOR i := 0 TO c.gsubrs.count DO c.gUsed[i] := FALSE END;
  FOR i := 0 TO c.nFDs - 1 DO
    FOR k := 0 TO c.fd[i].subrs.count DO c.fd[i].used[k] := FALSE END
  END;
  keep[0] := TRUE; NEW(comp, n); NEW(run, n);
  FOR g := 0 TO n - 1 DO comp[g] := FALSE; run[g] := FALSE END;
  FOR g := 0 TO n - 1 DO
    IF keep[g] & Mark(c, g, b, a) THEN
      IF b >= 0 THEN keep[b] := TRUE; comp[b] := TRUE END;
      IF a >= 0 THEN keep[a] := TRUE; comp[a] := TRUE END
    END
  END;
  (* a seac's components are run as glyphs of their own, so the
     subroutines they call are kept, whatever their ids; a component
     has none of its own (Type 2 forbids it) *)
  FOR g := 0 TO n - 1 DO
    IF keep[g] THEN run[g] := Mark(c, g, b, a) END
  END;

  (* the charset, and the new names' strings *)
  nNew := 0; NEW(new, 16); InitBuf(charset);
  IF c.cid THEN
    IF n > 1 THEN Put(charset, 2); PutN(charset, 1, 2); PutN(charset, n - 2, 2)
    ELSE Put(charset, 0)
    END
  ELSIF names # NIL THEN
    Put(charset, 0);
    FOR g := 1 TO n - 1 DO
      IF keep[g] & ~comp[g] & (g < LEN(names^)) & (names[g] # NIL) THEN
        sid := SidOf(c, names[g]^, new, nNew)
      ELSE sid := Sid(c, g)
      END;
      IF sid < 0 THEN sid := 0 END;
      PutN(charset, sid, 2)
    END
  ELSIF c.charset > 2 THEN
    PutBytes(charset, c.d, c.charset, c.charset + CharsetLen(c))
  END;

  InitBuf(data); PutString(data, name); InitBuf(nameIdx); PutIndex1(nameIdx, data);
  InitBuf(data); NEW(offs, c.strings.count + nNew + 1);
  FOR k := 0 TO c.strings.count - 1 DO
    offs[k] := data.n; Entry(c, c.strings, k, s, e); PutBytes(data, c.d, s, e)
  END;
  FOR k := 0 TO nNew - 1 DO
    offs[c.strings.count + k] := data.n; PutString(data, new[k]^)
  END;
  offs[c.strings.count + nNew] := data.n;
  InitBuf(strIdx); PutIndex(strIdx, c.strings.count + nNew, data, offs);
  InitBuf(gsubrs); SubsetIndex(c, c.gsubrs, c.gUsed, 0BH, gsubrs);
  InitBuf(cs); Charstrings(c, keep, run, widths, cs);
  InitBuf(fdSel);
  IF c.cid THEN PutBytes(fdSel, c.d, c.fdSelect, c.fdSelect + FDSelectLen(c)) END;

  (* the private DICTs, each followed by its subroutines, whose offset
     is from the DICT's start *)
  InitBuf(privs); NEW(privPos, c.nFDs); NEW(privLen, c.nFDs); NEW(privAt, c.nFDs);
  FOR i := 0 TO c.nFDs - 1 DO
    privAt[i] := privs.n; privPos[i] := 0;
    InitBuf(w); CopyDict(c, c.fd[i].ps, c.fd[i].pe, privateDict, w);
    IF c.fd[i].subrs.count > 0 THEN PutInt(w, w.n + 6); PutOp(w, 19) END;
    privLen[i] := w.n; PutBytes(privs, w.b, 0, w.n);
    IF c.fd[i].subrs.count > 0 THEN
      SubsetIndex(c, c.fd[i].subrs, c.fd[i].used, 0BH, privs)
    END
  END;
  IF c.bad THEN COPY("a damaged CFF table", why); RETURN FALSE END;

  (* laid out with offsets of 0, then written with those found *)
  csPos := 0; charsetPos := 0; fdSelPos := 0; fdArrPos := 0;
  Top; IF c.cid THEN FDArray ELSE InitBuf(fdArr) END;
  pos := 4 + nameIdx.n + topIdx.n + strIdx.n + gsubrs.n;
  charsetPos := pos; INC(pos, charset.n);
  fdSelPos := pos; INC(pos, fdSel.n);
  csPos := pos; INC(pos, cs.n);
  fdArrPos := pos; INC(pos, fdArr.n);
  FOR i := 0 TO c.nFDs - 1 DO privPos[i] := pos + privAt[i] END;
  Top; IF c.cid THEN FDArray END;

  InitBuf(w);
  Put(w, 1); Put(w, 0); Put(w, 4); Put(w, 4);
  PutBytes(w, nameIdx.b, 0, nameIdx.n); PutBytes(w, topIdx.b, 0, topIdx.n);
  PutBytes(w, strIdx.b, 0, strIdx.n); PutBytes(w, gsubrs.b, 0, gsubrs.n);
  PutBytes(w, charset.b, 0, charset.n); PutBytes(w, fdSel.b, 0, fdSel.n);
  PutBytes(w, cs.b, 0, cs.n); PutBytes(w, fdArr.b, 0, fdArr.n);
  PutBytes(w, privs.b, 0, privs.n);
  out := w.b; len := w.n;
  RETURN TRUE
END Subset;

PROCEDURE S(s: ARRAY OF CHAR);
  VAR i, j: LONGINT;
BEGIN
  (* s is names separated by spaces *)
  i := 0;
  WHILE s[i] # 0X DO
    j := 0;
    WHILE (s[i] # " ") & (s[i] # 0X) DO std[stdN][j] := s[i]; INC(i); INC(j) END;
    std[stdN][j] := 0X; INC(stdN);
    WHILE s[i] = " " DO INC(i) END
  END
END S;

(* Codes c to c+n-1 are SIDs sid to sid+n-1 *)
PROCEDURE E(c, sid, n: INTEGER);
BEGIN
  WHILE n > 0 DO stdEnc[c] := sid; INC(c); INC(sid); DEC(n) END
END E;

BEGIN
  (* the standard strings, Appendix A *)
  stdN := 0;
  S(".notdef space exclam quotedbl numbersign dollar percent");
  S("ampersand quoteright parenleft parenright asterisk plus");
  S("comma hyphen period slash zero one two three four five six");
  S("seven eight nine colon semicolon less equal greater question");
  S("at A B C D E F G H I J K L M N O P Q R S T U V W X Y Z");
  S("bracketleft backslash bracketright asciicircum underscore");
  S("quoteleft a b c d e f g h i j k l m n o p q r s t u v w x y");
  S("z braceleft bar braceright asciitilde exclamdown cent");
  S("sterling fraction yen florin section currency quotesingle");
  S("quotedblleft guillemotleft guilsinglleft guilsinglright fi");
  S("fl endash dagger daggerdbl periodcentered paragraph bullet");
  S("quotesinglbase quotedblbase quotedblright guillemotright");
  S("ellipsis perthousand questiondown grave acute circumflex");
  S("tilde macron breve dotaccent dieresis ring cedilla");
  S("hungarumlaut ogonek caron emdash AE ordfeminine Lslash");
  S("Oslash OE ordmasculine ae dotlessi lslash oslash oe");
  S("germandbls onesuperior logicalnot mu trademark Eth onehalf");
  S("plusminus Thorn onequarter divide brokenbar degree thorn");
  S("threequarters twosuperior registered minus eth multiply");
  S("threesuperior copyright Aacute Acircumflex Adieresis Agrave");
  S("Aring Atilde Ccedilla Eacute Ecircumflex Edieresis Egrave");
  S("Iacute Icircumflex Idieresis Igrave Ntilde Oacute");
  S("Ocircumflex Odieresis Ograve Otilde Scaron Uacute");
  S("Ucircumflex Udieresis Ugrave Yacute Ydieresis Zcaron aacute");
  S("acircumflex adieresis agrave aring atilde ccedilla eacute");
  S("ecircumflex edieresis egrave iacute icircumflex idieresis");
  S("igrave ntilde oacute ocircumflex odieresis ograve otilde");
  S("scaron uacute ucircumflex udieresis ugrave yacute ydieresis");
  S("zcaron exclamsmall Hungarumlautsmall dollaroldstyle");
  S("dollarsuperior ampersandsmall Acutesmall parenleftsuperior");
  S("parenrightsuperior twodotenleader onedotenleader");
  S("zerooldstyle oneoldstyle twooldstyle threeoldstyle");
  S("fouroldstyle fiveoldstyle sixoldstyle sevenoldstyle");
  S("eightoldstyle nineoldstyle commasuperior threequartersemdash");
  S("periodsuperior questionsmall asuperior bsuperior");
  S("centsuperior dsuperior esuperior isuperior lsuperior");
  S("msuperior nsuperior osuperior rsuperior ssuperior tsuperior");
  S("ff ffi ffl parenleftinferior parenrightinferior");
  S("Circumflexsmall hyphensuperior Gravesmall Asmall Bsmall");
  S("Csmall Dsmall Esmall Fsmall Gsmall Hsmall Ismall Jsmall");
  S("Ksmall Lsmall Msmall Nsmall Osmall Psmall Qsmall Rsmall");
  S("Ssmall Tsmall Usmall Vsmall Wsmall Xsmall Ysmall Zsmall");
  S("colonmonetary onefitted rupiah Tildesmall exclamdownsmall");
  S("centoldstyle Lslashsmall Scaronsmall Zcaronsmall");
  S("Dieresissmall Brevesmall Caronsmall Dotaccentsmall");
  S("Macronsmall figuredash hypheninferior Ogoneksmall Ringsmall");
  S("Cedillasmall questiondownsmall oneeighth threeeighths");
  S("fiveeighths seveneighths onethird twothirds zerosuperior");
  S("foursuperior fivesuperior sixsuperior sevensuperior");
  S("eightsuperior ninesuperior zeroinferior oneinferior");
  S("twoinferior threeinferior fourinferior fiveinferior");
  S("sixinferior seveninferior eightinferior nineinferior");
  S("centinferior dollarinferior periodinferior commainferior");
  S("Agravesmall Aacutesmall Acircumflexsmall Atildesmall");
  S("Adieresissmall Aringsmall AEsmall Ccedillasmall Egravesmall");
  S("Eacutesmall Ecircumflexsmall Edieresissmall Igravesmall");
  S("Iacutesmall Icircumflexsmall Idieresissmall Ethsmall");
  S("Ntildesmall Ogravesmall Oacutesmall Ocircumflexsmall");
  S("Otildesmall Odieresissmall OEsmall Oslashsmall Ugravesmall");
  S("Uacutesmall Ucircumflexsmall Udieresissmall Yacutesmall");
  S("Thornsmall Ydieresissmall 001.000 001.001 001.002 001.003");
  S("Black Bold Book Light Medium Regular Roman Semibold");
  ASSERT(stdN = nStd, 105);
  (* Standard Encoding, Appendix B: code to SID, 0 (.notdef) else *)
  FOR stdN := 0 TO 255 DO stdEnc[stdN] := 0 END;
  stdN := nStd;
  E(32, 1, 95);
  E(161, 96, 15);
  E(177, 111, 4);
  E(182, 115, 8);
  E(191, 123, 1);
  E(193, 124, 8);
  E(202, 132, 2);
  E(205, 134, 4);
  E(225, 138, 1);
  E(227, 139, 1);
  E(232, 140, 4);
  E(241, 144, 1);
  E(245, 145, 1);
  E(248, 146, 4);
END OpenTypeCff.
