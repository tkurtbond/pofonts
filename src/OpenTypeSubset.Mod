MODULE OpenTypeSubset;
(* OpenTypeSubset: subsets of an OpenType or TrueType font, for the back
   ends to embed (PLAN.md, Phase 14.3.5, decision 26): only the glyphs
   a document shows are kept, under their own glyph ids, so that the
   text that names them need not change, and the font's name is given
   a tag of six capitals, ABCDEF+Name, which PDF asks of a subset and
   which tells two subsets of one font apart.

   A TrueType font's subset is a TrueType font of the tables that
   drawing its glyphs needs: head, hhea, hmtx, maxp, loca, glyf and,
   if the font has them, cvt, fpgm and prep, whose instructions hint
   the glyphs. glyf keeps the data of each kept glyph and of the
   components of each kept composite, and every other glyph is made
   empty; loca is written long. cmap, name, post and the rest are left
   out: the back ends name glyphs by id (PDF's CIDToGIDMap, Type 42's
   CharStrings). A CFF font's subset is a bare CFF table, written by
   OpenTypeCff.Subset, as PDF's FontFile3 and PostScript's FontType 2
   take it.

   Like OpenType, it is given the font's bytes, does no input or
   output and imports nothing of Lout's (decision 27).

   Sources: Microsoft's OpenType specification, version 1.9.1,
   chapters "The OpenType font file", head, loca, glyf and maxp;
   the PDF Reference, 1.7, section 5.5.3, on subset tags.

   Written for polout (its PLAN.md, Phase 14.3), and moved here, to be
   shared with poroff (polout's decision 45, poroff's decision 12):
   BSD 3-Clause (LICENSE). *)

IMPORT OT := OpenType, Cff := OpenTypeCff;

TYPE
  Buf = RECORD b: OT.Bytes; n: LONGINT END;

  Dir = RECORD
    tag: ARRAY 5 OF CHAR;
    off, len: LONGINT     (* in the subset *)
  END;

CONST
  maxOut = 9;   (* tables in a TrueType subset *)

(* Writing *)

PROCEDURE InitBuf(VAR w: Buf);
BEGIN NEW(w.b, 4096); w.n := 0
END InitBuf;

PROCEDURE Put(VAR w: Buf; v: LONGINT);
  VAR b: OT.Bytes; i: LONGINT;
BEGIN
  IF w.n = LEN(w.b^) THEN
    NEW(b, 2 * LEN(w.b^));
    FOR i := 0 TO w.n - 1 DO b[i] := w.b[i] END;
    w.b := b
  END;
  w.b[w.n] := CHR(v MOD 256); INC(w.n)
END Put;

PROCEDURE PutN(VAR w: Buf; v, n: LONGINT);
BEGIN
  WHILE n > 0 DO DEC(n); Put(w, ASH(v, -8 * n)) END
END PutN;

PROCEDURE PutBytes(VAR w: Buf; d: OT.Bytes; s, e: LONGINT);
BEGIN
  WHILE s < e DO Put(w, ORD(d[s])); INC(s) END
END PutBytes;

PROCEDURE Pad(VAR w: Buf);
BEGIN
  WHILE w.n MOD 4 # 0 DO Put(w, 0) END
END Pad;

(* v, n bytes, the high first, at w.b[i] *)
PROCEDURE SetN(VAR w: Buf; i, v, n: LONGINT);
BEGIN
  WHILE n > 0 DO DEC(n); w.b[i] := CHR(ASH(v, -8 * n) MOD 256); INC(i) END
END SetN;

(* The table checksum of w.b[s .. s+len-1], padded with zeros *)
PROCEDURE CheckSum(VAR w: Buf; s, len: LONGINT): LONGINT;
  VAR sum, i, k, v: LONGINT;
BEGIN
  sum := 0; i := 0;
  WHILE i < len DO
    v := 0;
    FOR k := 0 TO 3 DO
      v := v * 256;
      IF i + k < len THEN INC(v, ORD(w.b[s + i + k])) END
    END;
    sum := (sum + v) MOD 100000000H;
    INC(i, 4)
  END;
  RETURN sum
END CheckSum;

(* The tag *)

(* A subset's tag, six capitals, from the font's name (its PostScript
   name, as the caller chooses it) and the glyphs kept, so that two subsets of a font that keep other glyphs (as two
   documents may) are named apart, while a document's runs, which keep
   the same glyphs, name it alike *)
PROCEDURE Tag*(f: OT.Font; name: ARRAY OF CHAR; keep: Cff.Used;
               VAR tag: ARRAY OF CHAR);
  VAR h, g, i: LONGINT;

  PROCEDURE Mix(v: LONGINT);
  BEGIN h := ((h MOD 1000000H) * 1000193H + v) MOD 100000000H
  END Mix;

BEGIN
  h := 811C9DC5H; i := 0;
  WHILE (i < LEN(name)) & (name[i] # 0X) DO Mix(ORD(name[i])); INC(i) END;
  Mix(f.numGlyphs);
  FOR g := 0 TO f.numGlyphs - 1 DO
    IF (g < LEN(keep^)) & keep[g] THEN Mix(g MOD 256); Mix(g DIV 256) END
  END;
  FOR i := 0 TO 5 DO tag[i] := CHR(ORD("A") + h MOD 26); h := h DIV 26 END;
  tag[6] := 0X
END Tag;

(* TrueType *)

(* keep, with .notdef and every component of a kept composite *)
PROCEDURE Close(f: OT.Font; keep: Cff.Used);
  VAR g, k, n: LONGINT; c: OT.Ints; more: BOOLEAN;
BEGIN
  keep[0] := TRUE;
  REPEAT
    more := FALSE;
    FOR g := 0 TO f.numGlyphs - 1 DO
      IF keep[g] THEN
        OT.Components(f, g, c, n);
        FOR k := 0 TO n - 1 DO
          IF (c[k] < f.numGlyphs) & ~keep[c[k]] THEN keep[c[k]] := TRUE; more := TRUE END
        END
      END
    END
  UNTIL ~more OR f.bad
END Close;

PROCEDURE TrueType(f: OT.Font; keep: Cff.Used; VAR out: OT.Bytes;
                   VAR len: LONGINT; VAR why: ARRAY OF CHAR): BOOLEAN;
  VAR w, glyf: Buf; dir: ARRAY maxOut OF Dir; loca: OT.Ints;
    nOut, i, g, o, n, head, sum, sr, es: LONGINT;

  (* table t, if the font has it, copied *)
  PROCEDURE Copy(t: ARRAY OF CHAR; need: BOOLEAN): BOOLEAN;
    VAR o, n: LONGINT;
  BEGIN
    IF ~OT.Table(f, t, o, n) THEN RETURN ~need END;
    COPY(t, dir[nOut].tag); dir[nOut].off := w.n; dir[nOut].len := n;
    PutBytes(w, f.data, o, o + n); Pad(w); INC(nOut);
    RETURN TRUE
  END Copy;

  PROCEDURE Add(t: ARRAY OF CHAR; VAR b: Buf);
  BEGIN
    COPY(t, dir[nOut].tag); dir[nOut].off := w.n; dir[nOut].len := b.n;
    PutBytes(w, b.b, 0, b.n); Pad(w); INC(nOut)
  END Add;

BEGIN
  Close(f, keep);
  InitBuf(glyf); NEW(loca, f.numGlyphs + 1);
  FOR g := 0 TO f.numGlyphs - 1 DO
    loca[g] := glyf.n;
    IF keep[g] THEN OT.GlyfData(f, g, o, n); PutBytes(glyf, f.data, o, o + n); Pad(glyf) END
  END;
  loca[f.numGlyphs] := glyf.n;
  IF f.bad THEN COPY("font file damaged", why); RETURN FALSE END;

  (* the directory, filled in below; its tables in their tags' order *)
  InitBuf(w);
  FOR i := 0 TO 12 + 16 * maxOut - 1 DO Put(w, 0) END;
  nOut := 0;
  IF ~Copy("cvt ", FALSE) OR ~Copy("fpgm", FALSE) THEN END;
  Add("glyf", glyf);
  head := nOut;
  IF ~Copy("head", TRUE) OR ~Copy("hhea", TRUE) OR ~Copy("hmtx", TRUE) THEN
    COPY("no head, hhea or hmtx table in font", why); RETURN FALSE
  END;
  InitBuf(glyf);
  FOR g := 0 TO f.numGlyphs DO PutN(glyf, loca[g], 4) END;
  Add("loca", glyf);
  IF ~Copy("maxp", TRUE) THEN COPY("no maxp table in font", why); RETURN FALSE END;
  IF ~Copy("prep", FALSE) THEN END;
  IF dir[head].len < 54 THEN COPY("a short head table in font", why); RETURN FALSE END;

  (* the head: long loca, and the adjustment after the sums *)
  SetN(w, dir[head].off + 8, 0, 4);
  SetN(w, dir[head].off + 50, 1, 2);

  (* the directory, moved up to the tables if it holds fewer than
     maxOut: the tables are moved instead, as their offsets are from
     the file's start *)
  i := 16 * (maxOut - nOut);
  IF i > 0 THEN
    FOR g := 12 + 16 * nOut TO w.n - i - 1 DO w.b[g] := w.b[g + i] END;
    DEC(w.n, i);
    FOR g := 0 TO nOut - 1 DO DEC(dir[g].off, i) END
  END;
  sr := 1; es := 0;
  WHILE 2 * sr <= nOut DO sr := 2 * sr; INC(es) END;
  SetN(w, 0, 10000H, 4); SetN(w, 4, nOut, 2);
  SetN(w, 6, 16 * sr, 2); SetN(w, 8, es, 2); SetN(w, 10, 16 * (nOut - sr), 2);
  FOR g := 0 TO nOut - 1 DO
    o := 12 + 16 * g;
    FOR i := 0 TO 3 DO w.b[o + i] := dir[g].tag[i] END;
    SetN(w, o + 4, CheckSum(w, dir[g].off, dir[g].len), 4);
    SetN(w, o + 8, dir[g].off, 4); SetN(w, o + 12, dir[g].len, 4)
  END;
  sum := CheckSum(w, 0, w.n);
  SetN(w, dir[head].off + 8, (0B1B0AFBAH - sum) MOD 100000000H, 4);
  out := w.b; len := w.n;
  RETURN TRUE
END TrueType;

(* A subset of font f that keeps glyph g if keep[g] (keep has at least
   f.numGlyphs elements, and is changed to say what the subset keeps:
   .notdef, composites' components, seac's), in out[0 .. len-1]: a
   TrueType font if f's outlines are TrueType, else a CFF table named
   name, its glyphs renamed by names (OpenTypeCff.Subset). FALSE,
   with why, if f is damaged. *)
PROCEDURE Subset*(f: OT.Font; keep: Cff.Used; name: ARRAY OF CHAR;
                  names: Cff.Names; VAR out: OT.Bytes; VAR len: LONGINT;
                  VAR why: ARRAY OF CHAR): BOOLEAN;
  VAR widths: Cff.Widths; g: LONGINT;
BEGIN
  IF LEN(keep^) < f.numGlyphs THEN
    COPY("fewer glyphs to keep than the font has", why); RETURN FALSE
  ELSIF f.outlines = OT.trueType THEN RETURN TrueType(f, keep, out, len, why)
  ELSE
    (* hmtx's widths, which text was set by, for a glyph that cannot
       be run, whose own width cannot be known *)
    NEW(widths, f.numGlyphs);
    FOR g := 0 TO f.numGlyphs - 1 DO widths[g] := OT.Advance(f, g) END;
    RETURN Cff.Subset(f.cffFont, keep, name, names, widths, out, len, why)
  END
END Subset;

END OpenTypeSubset.
