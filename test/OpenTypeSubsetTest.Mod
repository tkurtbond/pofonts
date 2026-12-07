MODULE OpenTypeSubsetTest;
(* Tests of OpenTypeSubset and OpenTypeCff.Subset (polout's PLAN.md, Phase
   14.3.5): subsets of the test fonts (test/fonts) and of
   polout's tools/mkcfftest's CFF tables, each written to a file here, for
   fontforge, ghostscript and mutool to look at too, and read again:
   every glyph keeps its id and its width, each glyph kept (with those
   it needs: .notdef, a composite's components, a seac's base and
   accent) keeps its outline's box and its name, or the name given it,
   and every other glyph is empty. The tags are printed, as they must
   not change from one run, or host, to the next. *)

IMPORT Out, Strings, Files, OT := OpenType, Cff := OpenTypeCff, Sub := OpenTypeSubset;

VAR failed: BOOLEAN;

PROCEDURE ReadFile(name: ARRAY OF CHAR; VAR d: OT.Bytes; VAR len: LONGINT);
  VAR f: Files.File; r: Files.Rider;
BEGIN
  f := Files.Old(name);
  ASSERT(f # NIL);
  len := Files.Length(f);
  NEW(d, len + 1);
  Files.Set(r, f, 0); Files.ReadBytes(r, d^, len);
  ASSERT(r.res = 0);
  Files.Close(f)
END ReadFile;

PROCEDURE WriteFile(name: ARRAY OF CHAR; d: OT.Bytes; len: LONGINT);
  VAR f: Files.File; r: Files.Rider;
BEGIN
  f := Files.New(name);
  ASSERT(f # NIL);
  Files.Set(r, f, 0); Files.WriteBytes(r, d^, len);
  Files.Register(f); Files.Close(f)
END WriteFile;

PROCEDURE Int(v: LONGINT);
BEGIN Out.Int(v, 0)
END Int;

PROCEDURE Check(ok: BOOLEAN; what: ARRAY OF CHAR);
BEGIN
  IF ok THEN Out.String("ok   - ") ELSE Out.String("FAIL - "); failed := TRUE END;
  Out.String(what); Out.Ln
END Check;

(* Font file d opened, with every table that a subset needs read *)
PROCEDURE Open(d: OT.Bytes; len: LONGINT; VAR f: OT.Font): BOOLEAN;
  VAR e: OT.Error; n: LONGINT;
BEGIN
  NEW(f);
  IF ~OT.Open(f, d, len, e) OR ~OT.ReadHead(f, e) OR ~OT.ReadMaxp(f, e)
      OR ~OT.ReadHhea(f, e) OR ~OT.ReadHmtx(f, n, e) THEN RETURN FALSE
  END;
  IF OT.ReadPost(f, e) & OT.ReadName(f, e) & OT.ReadCmap(f, e) THEN END;
  IF f.outlines = OT.trueType THEN RETURN OT.ReadGlyf(f, n, e)
  ELSE RETURN OT.ReadCff(f, e)
  END
END Open;

(* The font's PostScript name, nameID 6, Windows's else Macintosh's,
   in ASCII *)
PROCEDURE PSName(f: OT.Font; VAR s: ARRAY OF CHAR);
  VAR i, p, e, l, id, o, n, k, j, step, best: LONGINT;
BEGIN
  best := -1; s[0] := 0X;
  FOR i := 0 TO f.nameCount - 1 DO
    OT.NameRecord(f, i, p, e, l, id, o, n);
    IF (id = 6) & ((p = 3) OR (p = 1) & (best < 0)) & (best # 3) THEN
      best := p;
      IF p = 3 THEN step := 2 ELSE step := 1 END;
      k := 0; j := step - 1;
      WHILE (j < n) & (k < LEN(s) - 1) DO
        s[k] := CHR(OT.U8(f, o + j)); INC(k); INC(j, step)
      END;
      s[k] := 0X
    END
  END
END PSName;

(* The glyph named s: by the CFF table's names, else post's, else
   through cmap *)
PROCEDURE GlyphByName(f: OT.Font; s: ARRAY OF CHAR): LONGINT;
  VAR g, i, p, e, o: LONGINT; n: ARRAY 64 OF CHAR;
BEGIN
  FOR g := 0 TO f.numGlyphs - 1 DO
    IF f.outlines = OT.cff THEN Cff.GlyphName(f.cffFont, g, n)
    ELSE OT.PostName(f, g, n)
    END;
    IF n = s THEN RETURN g END
  END;
  FOR i := 0 TO f.cmapCount - 1 DO
    OT.CmapRecord(f, i, p, e, o);
    IF (p = 3) & (e = 1) & (OT.CmapFormat(f, o) = 4) THEN
      RETURN OT.CmapGlyph(f, o, OT.NameUnicode(s))
    END
  END;
  RETURN -1
END GlyphByName;

(* Glyph g's box: its glyf header's, or its CFF charstring's *)
PROCEDURE Box(f: OT.Font; g: LONGINT; VAR x0, y0, x1, y1: LONGREAL): BOOLEAN;
  VAR a, b, c, d: LONGINT;
BEGIN
  IF f.outlines = OT.cff THEN RETURN Cff.Box(f.cffFont, g, x0, y0, x1, y1) END;
  IF OT.GlyfBox(f, g, a, b, c, d) THEN END;
  x0 := a; y0 := b; x1 := c; y1 := d;
  RETURN TRUE
END Box;

PROCEDURE Kept(keep: Cff.Used; n: LONGINT);
  VAR g: LONGINT;
BEGIN
  Out.String("kept:");
  FOR g := 0 TO n - 1 DO
    IF keep[g] THEN Out.Char(" "); Int(g) END
  END;
  Out.Ln
END Kept;

(* A subset of font file name keeping the glyphs named in glyphs (names
   between spaces), written to file out *)
PROCEDURE Font(name, glyphs, out: ARRAY OF CHAR);
  VAR d, s: OT.Bytes; len, slen, g, i, j, o1, n1, o2, n2: LONGINT;
    f, t: OT.Font; c: Cff.Cff; keep: Cff.Used; why: ARRAY 128 OF CHAR;
    w, tag, ps: ARRAY 64 OF CHAR; full: ARRAY 200 OF CHAR;
    a0, b0, a1, b1, x0, y0, x1, y1: LONGREAL; same, empty, names: BOOLEAN;
    n1s, n2s: ARRAY 64 OF CHAR;
BEGIN
  Out.String("# "); Out.String(name); Out.Ln;
  ReadFile(name, d, len);
  ASSERT(Open(d, len, f)); PSName(f, ps);
  NEW(keep, f.numGlyphs);
  FOR g := 0 TO f.numGlyphs - 1 DO keep[g] := FALSE END;
  i := 0;
  WHILE glyphs[i] # 0X DO
    j := 0;
    WHILE (glyphs[i] # 0X) & (glyphs[i] # " ") DO w[j] := glyphs[i]; INC(i); INC(j) END;
    w[j] := 0X;
    IF glyphs[i] = " " THEN INC(i) END;
    g := GlyphByName(f, w);
    ASSERT(g >= 0);
    keep[g] := TRUE
  END;
  Sub.Tag(f, ps, keep, tag);
  Out.String("tag: "); Out.String(tag); Out.Ln;
  COPY(tag, full); Strings.Append("+", full); Strings.Append(ps, full);
  Check(Sub.Subset(f, keep, full, NIL, s, slen, why), "subset written");
  Kept(keep, f.numGlyphs);
  WriteFile(out, s, slen);

  same := TRUE; empty := TRUE; names := TRUE;
  IF f.outlines = OT.trueType THEN
    Check(Open(s, slen, t), "subset opens");
    Check(t.numGlyphs = f.numGlyphs, "glyph count kept");
    FOR g := 0 TO f.numGlyphs - 1 DO
      IF OT.Advance(t, g) # OT.Advance(f, g) THEN same := FALSE END;
      OT.GlyfData(f, g, o1, n1); OT.GlyfData(t, g, o2, n2);
      IF keep[g] THEN
        ASSERT(Box(f, g, a0, b0, a1, b1)); ASSERT(Box(t, g, x0, y0, x1, y1));
        IF (n1 # n2) OR (a0 # x0) OR (b0 # y0) OR (a1 # x1) OR (b1 # y1) THEN same := FALSE END
      ELSIF n2 # 0 THEN empty := FALSE
      END
    END;
    Check(~t.bad, "subset not damaged")
  ELSE
    Check(Cff.Open(s, 0, slen, c, why), "subset opens");
    Check(c.numGlyphs = f.numGlyphs, "glyph count kept");
    FOR g := 0 TO f.numGlyphs - 1 DO
      ASSERT(Cff.Box(c, g, x0, y0, x1, y1));
      IF keep[g] THEN
        ASSERT(Box(f, g, a0, b0, a1, b1));
        IF (a0 # x0) OR (b0 # y0) OR (a1 # x1) OR (b1 # y1) THEN same := FALSE END;
        Cff.GlyphName(f.cffFont, g, n1s); Cff.GlyphName(c, g, n2s);
        IF n1s # n2s THEN names := FALSE END
      ELSIF (x0 # 0) OR (y0 # 0) OR (x1 # 0) OR (y1 # 0) THEN empty := FALSE
      END
    END;
    Check(names, "kept glyphs' names kept");
    Check(~c.bad, "subset not damaged")
  END;
  Check(same, "kept glyphs' widths and boxes kept");
  Check(empty, "other glyphs empty")
END Font;

(* A subset of bare CFF table name keeping the glyphs in ids, with
   glyph ren renamed to the name to, if ren >= 0, which it takes if
   renamed (a seac's component keeps its name) *)
PROCEDURE Bare(name: ARRAY OF CHAR; ids: SET;
               ren: LONGINT; to: ARRAY OF CHAR; renamed: BOOLEAN;
               out: ARRAY OF CHAR);
  VAR d, s: OT.Bytes; len, slen, g, k: LONGINT; c, t: Cff.Cff;
    keep: Cff.Used; names: Cff.Names; why: ARRAY 128 OF CHAR;
    n1, n2: ARRAY 64 OF CHAR; ok1, ok2, same, empty, named: BOOLEAN;
    a0, b0, a1, b1, x0, y0, x1, y1: LONGREAL;
BEGIN
  Out.String("# "); Out.String(name); Out.String(", keeping");
  FOR k := 0 TO MAX(SET) DO
    IF k IN ids THEN Out.Char(" "); Int(k) END
  END;
  Out.Ln;
  ReadFile(name, d, len);
  ASSERT(Cff.Open(d, 0, len, c, why));
  NEW(keep, c.numGlyphs);
  FOR g := 0 TO c.numGlyphs - 1 DO keep[g] := (g <= MAX(SET)) & (g IN ids) END;
  names := NIL;
  IF ren >= 0 THEN
    NEW(names, c.numGlyphs);
    NEW(names[ren], 64); COPY(to, names[ren]^)
  END;
  Check(Cff.Subset(c, keep, "ABCDEF+Test", names, NIL, s, slen, why), "subset written");
  Kept(keep, c.numGlyphs);
  WriteFile(out, s, slen);
  Check(Cff.Open(s, 0, slen, t, why), "subset opens");
  Check((t.numGlyphs = c.numGlyphs) & (t.cid = c.cid), "glyph count and kind kept");
  same := TRUE; empty := TRUE; named := TRUE;
  FOR g := 0 TO c.numGlyphs - 1 DO
    ok1 := Cff.Box(c, g, a0, b0, a1, b1); ok2 := Cff.Box(t, g, x0, y0, x1, y1);
    IF keep[g] THEN
      IF (ok1 # ok2) OR (a0 # x0) OR (b0 # y0) OR (a1 # x1) OR (b1 # y1) THEN
        same := FALSE; Out.String("  differs: "); Int(g); Out.Ln
      END;
      Cff.GlyphName(c, g, n1); Cff.GlyphName(t, g, n2);
      IF (g = ren) & renamed THEN COPY(to, n1) END;
      IF n1 # n2 THEN
        named := FALSE;
        Out.String("  named: "); Int(g); Out.Char(" "); Out.String(n2); Out.Ln
      END
    ELSIF ~ok2 OR (x0 # 0) OR (y0 # 0) OR (x1 # 0) OR (y1 # 0) THEN empty := FALSE
    END
  END;
  Check(same, "kept glyphs' boxes kept, or not run as before");
  Check(named, "kept glyphs' names kept or given");
  Check(empty, "other glyphs empty");
  Check(~t.bad, "subset not damaged")
END Bare;

BEGIN
  failed := FALSE;
  Font("../../test/fonts/PoloutTestSans.ttf", "H e l o Aacute fi", "sub-sans.ttf");
  Font("../../test/fonts/PoloutTestSansK.ttf", "A V W a v", "sub-sansk.ttf");
  Font("../../test/fonts/PoloutTestSerif.otf", "H e l o Aacute fi", "sub-serif.cff");
  (* G calls subroutines; I is a seac of A and acute *)
  Bare("../../test/fonts/PoloutTestCharstrings.cff", {7, 9}, -1, "", FALSE, "sub-cs1.cff");
  Bare("../../test/fonts/PoloutTestCharstrings.cff", {1, 7, 9}, 1, "Alpha", FALSE, "sub-cs2.cff");
  Bare("../../test/fonts/PoloutTestCharstrings.cff", {1, 3}, 1, "Alpha", TRUE, "sub-cs4.cff");
  Bare("../../test/fonts/PoloutTestCharstrings.cff", {3}, 3, "space", TRUE, "sub-cs3.cff");
  Bare("../../test/fonts/PoloutTestCid.cff", {1, 2}, -1, "", FALSE, "sub-cid.cff");
  IF failed THEN Out.String("FAILED"); Out.Ln END
END OpenTypeSubsetTest.
