MODULE OpenTypePSTest;
(* Tests of OpenTypePS (PLAN.md, Phase 3; polout's PLAN.md, 14.3.7 and
   decision 51): a subset of each kind of test font written as a
   PostScript font resource, a TrueType font as a Type 42 font
   (Type42), a CFF font as a FontType 2 font (Type2), a CID-keyed CFF
   font as a FontType 3 font over its CIDFont (CidType3).

   Each resource's text is printed, but for its data (Type 42's hex
   strings, the ASCII85 that FontSetInit's StartData reads), whose
   lines are counted; the data is decoded and must be the subset's
   bytes, after "/name length StartData " for a CFF font, and a
   Type 42 font's strings must be no longer than the specification
   allows. Each glyph is shown by its own name and, for one, by a
   second name, which Type2 must add to CharStrings and the others
   list as they list any name. Then the failures: a CFF font of the
   wrong kind for each of Type2 and CidType3, a glyph not in the
   subset, and a TrueType subset whose tables do not fit it.

   Each resource is written, with a page that shows its glyphs by code
   and by glyphshow, to a file here (ps-sans.ps, ps-serif.ps,
   ps-cid.ps), for ghostscript to draw. *)

IMPORT Out, Files, OT := OpenType, Cff := OpenTypeCff,
  Sub := OpenTypeSubset, PSF := OpenTypePS;

CONST
  maxString = 65532;  (* a Type 42 string's bytes, its 0 not counted *)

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

(* The glyph named s: by its own name, else by its character in a
   Windows Unicode cmap (a CID-keyed font's glyphs have no names) *)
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

PROCEDURE NewName(s: ARRAY OF CHAR): Cff.Name;
  VAR n: Cff.Name; i: LONGINT;
BEGIN
  i := 0; WHILE s[i] # 0X DO INC(i) END;
  NEW(n, i + 1); COPY(s, n^); RETURN n
END NewName;

PROCEDURE Append(VAR s: ARRAY OF CHAR; t: ARRAY OF CHAR);
  VAR i, j: LONGINT;
BEGIN
  i := 0; WHILE s[i] # 0X DO INC(i) END;
  j := 0; WHILE t[j] # 0X DO s[i] := t[j]; INC(i); INC(j) END;
  s[i] := 0X
END Append;

(* Writing a file *)

PROCEDURE WS(VAR r: Files.Rider; s: ARRAY OF CHAR);
  VAR i: LONGINT;
BEGIN
  i := 0; WHILE s[i] # 0X DO Files.Write(r, s[i]); INC(i) END
END WS;

(* The resource out[0 .. len-1], and a page showing its glyphs: by
   code, H e l l o, then Aacute (193) and fi (174), then by glyphshow,
   fi and the second name, ell *)
PROCEDURE WritePS(file, name: ARRAY OF CHAR; out: OT.Bytes; len: LONGINT);
  VAR f: Files.File; r: Files.Rider;
BEGIN
  f := Files.New(file); ASSERT(f # NIL); Files.Set(r, f, 0);
  WS(r, "%!PS-Adobe-3.0"); Files.Write(r, 0AX);
  Files.WriteBytes(r, out^, len);
  WS(r, "/"); WS(r, name); WS(r, " findfont 48 scalefont setfont"); Files.Write(r, 0AX);
  WS(r, "72 600 moveto (Hello\301\256) show /fi glyphshow /ell glyphshow"); Files.Write(r, 0AX);
  WS(r, "showpage"); Files.Write(r, 0AX);
  Files.Register(f); Files.Close(f)
END WritePS;

(* Reading the resource back *)

(* The line of out[0 .. len-1] at p, in line, without its newline; p
   moved past it *)
PROCEDURE Line(out: OT.Bytes; len: LONGINT; VAR p: LONGINT; VAR line: ARRAY OF CHAR);
  VAR k: LONGINT;
BEGIN
  k := 0;
  WHILE (p < len) & (out[p] # 0AX) DO
    IF k < LEN(line) - 1 THEN line[k] := out[p]; INC(k) END;
    INC(p)
  END;
  line[k] := 0X;
  IF p < len THEN INC(p) END
END Line;

PROCEDURE HexDigit(c: CHAR): LONGINT;
BEGIN
  IF (c >= "0") & (c <= "9") THEN RETURN ORD(c) - ORD("0")
  ELSIF (c >= "A") & (c <= "F") THEN RETURN ORD(c) - ORD("A") + 10
  ELSE RETURN -1
  END
END HexDigit;

(* Whether b[0 .. n-1] is want[0 .. wlen-1] *)
PROCEDURE Same(b: OT.Bytes; n: LONGINT; want: OT.Bytes; wlen: LONGINT): BOOLEAN;
  VAR i: LONGINT;
BEGIN
  IF n # wlen THEN RETURN FALSE END;
  FOR i := 0 TO n - 1 DO
    IF b[i] # want[i] THEN RETURN FALSE END
  END;
  RETURN TRUE
END Same;

(* The resource's text printed, its data lines counted and decoded:
   Type 42's strings, which must be the subset s[0 .. slen-1], or the
   ASCII85, which must be head and the subset *)
PROCEDURE Show(out: OT.Bytes; len: LONGINT; head: ARRAY OF CHAR;
               s: OT.Bytes; slen: LONGINT);
  VAR p, n, lines, strings, sn, i, k, v, h, l: LONGINT; line: ARRAY 256 OF CHAR;
    b: OT.Bytes; hex, a85, long, ok, last: BOOLEAN; c: CHAR;
    g: ARRAY 5 OF LONGINT;

  PROCEDURE Add(x: LONGINT);
  BEGIN
    IF n < LEN(b^) THEN b[n] := CHR(x) END; INC(n)
  END Add;

  PROCEDURE Group(m: LONGINT);  (* the m+1 digits in g as m bytes *)
    VAR j: LONGINT;
  BEGIN
    FOR j := m + 1 TO 4 DO g[j] := 84 END;
    v := 0; FOR j := 0 TO 4 DO v := v * 85 + g[j] END;
    (* LONGINT has 64 bits under -OC, so v, below 85^5, fits *)
    IF m >= 1 THEN Add(ASH(v, -24) MOD 256) END;
    IF m >= 2 THEN Add(ASH(v, -16) MOD 256) END;
    IF m >= 3 THEN Add(ASH(v, -8) MOD 256) END;
    IF m >= 4 THEN Add(v MOD 256) END
  END Group;

BEGIN
  NEW(b, slen + 512); n := 0;
  p := 0; hex := FALSE; a85 := FALSE; long := FALSE; ok := TRUE;
  lines := 0; strings := 0; sn := 0; k := 0; h := -1;
  WHILE p < len DO
    Line(out, len, p, line);
    IF hex & (line = "] def") THEN hex := FALSE;
      Out.String("  ("); Out.Int(lines, 0); Out.String(" lines of hex in ");
      Out.Int(strings, 0); Out.String(" strings)"); Out.Ln
    END;
    IF hex THEN
      INC(lines); i := 0;
      WHILE line[i] # 0X DO
        c := line[i];
        IF c = "<" THEN INC(strings); sn := 0
        ELSIF c = ">" THEN
          (* the string's last byte is the 0 added to it *)
          IF (n = 0) OR (b[n - 1] # 0X) THEN ok := FALSE END;
          DEC(n); DEC(sn);
          IF sn > maxString THEN long := TRUE END
        ELSIF h < 0 THEN h := HexDigit(c); IF h < 0 THEN ok := FALSE END
        ELSE
          l := HexDigit(c); IF l < 0 THEN ok := FALSE END;
          Add(h * 16 + l); INC(sn); h := -1
        END;
        INC(i)
      END
    ELSIF a85 THEN
      INC(lines); i := 0; last := FALSE;
      WHILE line[i] # 0X DO
        c := line[i];
        IF c = "~" THEN
          IF k > 0 THEN Group(k - 1) END;
          k := 0; last := TRUE; a85 := FALSE
        ELSIF last OR (c = " ") THEN
        ELSIF (c = "z") & (k = 0) THEN Add(0); Add(0); Add(0); Add(0)
        ELSIF (c >= "!") & (c <= "u") THEN
          g[k] := ORD(c) - ORD("!"); INC(k);
          IF k = 5 THEN Group(4); k := 0 END
        ELSE ok := FALSE
        END;
        INC(i)
      END;
      IF ~a85 THEN
        Out.String("  ("); Out.Int(lines, 0); Out.String(" lines of ASCII85)"); Out.Ln
      END
    ELSE
      Out.String("  "); Out.String(line); Out.Ln
    END;
    IF line = "/sfnts [" THEN hex := TRUE; lines := 0
    ELSIF line = "currentfile /ASCII85Decode filter cvx exec" THEN a85 := TRUE; lines := 0
    END
  END;
  IF head = "" THEN
    Check(ok & Same(b, n, s, slen), "the strings are the subset");
    Check(~long, "no string is too long")
  ELSE
    i := 0; WHILE head[i] # 0X DO INC(i) END;
    ok := ok & (n = i + slen);
    IF ok THEN
      FOR k := 0 TO i - 1 DO
        IF b[k] # head[k] THEN ok := FALSE END
      END;
      FOR k := 0 TO slen - 1 DO
        IF b[i + k] # s[k] THEN ok := FALSE END
      END
    END;
    Check(ok, "the ASCII85 is StartData's and the subset")
  END
END Show;

(* A subset of font file name, written as a resource of the kind for
   it under the font's own name, with glyphs H e l o Aacute fi, l
   shown by ell too, and encoded by code as WritePS shows them *)
PROCEDURE Font(name, file: ARRAY OF CHAR);
  CONST glyphNames = "H e l o Aacute fi";
  VAR d, s, out: OT.Bytes; len, slen, outLen, g, i, j, n: LONGINT;
    f: OT.Font; c: Cff.Cff; keep: Cff.Used; names: Cff.Names;
    enc: PSF.Encoding; glyphs: PSF.Glyphs; why: ARRAY 128 OF CHAR;
    w, ps: ARRAY 64 OF CHAR; head: ARRAY 128 OF CHAR; ok: BOOLEAN;
    e: OT.Error;

  PROCEDURE Code(w: ARRAY OF CHAR): LONGINT;
  BEGIN
    IF w = "Aacute" THEN RETURN 193
    ELSIF w = "fi" THEN RETURN 174
    ELSE RETURN ORD(w[0])
    END
  END Code;

BEGIN
  Out.String("# "); Out.String(name); Out.Ln;
  ReadFile(name, d, len);
  ASSERT(Open(d, len, f));
  ASSERT(OT.ReadName(f, e) & OT.PostScriptName(f, ps));
  NEW(keep, f.numGlyphs); NEW(names, f.numGlyphs);
  FOR g := 0 TO f.numGlyphs - 1 DO keep[g] := FALSE; names[g] := NIL END;
  keep[0] := TRUE;
  FOR i := 0 TO 255 DO enc[i] := NIL END;
  NEW(glyphs, 8); n := 0;
  i := 0;
  WHILE glyphNames[i] # 0X DO
    j := 0;
    WHILE (glyphNames[i] # 0X) & (glyphNames[i] # " ") DO w[j] := glyphNames[i]; INC(i); INC(j) END;
    w[j] := 0X;
    IF glyphNames[i] = " " THEN INC(i) END;
    g := GlyphByName(f, w);
    ASSERT(g > 0);
    keep[g] := TRUE; names[g] := NewName(w);
    glyphs[n].name := names[g]; glyphs[n].gid := g; INC(n);
    enc[Code(w)] := names[g]
  END;
  glyphs[n].name := NewName("ell"); glyphs[n].gid := GlyphByName(f, "l"); INC(n);
  Check(Sub.Subset(f, keep, ps, names, s, slen, why), "subset written");

  IF f.outlines = OT.trueType THEN
    ok := PSF.Type42(f, s, slen, ps, enc, glyphs, n, out, outLen, why);
    Check(ok, "Type42");
    IF ok THEN Show(out, outLen, "", s, slen) END
  ELSE
    ASSERT(Cff.Open(s, 0, slen, c, why));
    head := "/"; Cff.FontName(c, w); i := 0;
    WHILE w[i] # 0X DO head[i + 1] := w[i]; INC(i) END;
    head[i + 1] := " "; j := i + 2;
    (* slen's digits *)
    g := slen; i := 0;
    REPEAT w[i] := CHR(ORD("0") + g MOD 10); g := g DIV 10; INC(i) UNTIL g = 0;
    REPEAT DEC(i); head[j] := w[i]; INC(j) UNTIL i = 0;
    head[j] := 0X;
    Append(head, " StartData ");
    IF c.cid THEN
      ok := PSF.CidType3(f, s, slen, ps, enc, glyphs, n, out, outLen, why);
      Check(ok, "CidType3")
    ELSE
      ok := PSF.Type2(s, slen, ps, enc, glyphs, n, out, outLen, why);
      Check(ok, "Type2")
    END;
    IF ok THEN Show(out, outLen, head, s, slen) END
  END;
  IF ok THEN WritePS(file, ps, out, outLen) END
END Font;

(* A subset of font file name keeping .notdef and glyph g, for a
   failure *)
PROCEDURE Small(name: ARRAY OF CHAR; g: LONGINT; VAR f: OT.Font;
                VAR s: OT.Bytes; VAR slen: LONGINT; VAR glyphs: PSF.Glyphs);
  VAR d: OT.Bytes; len, k: LONGINT; keep: Cff.Used; why: ARRAY 128 OF CHAR;
BEGIN
  ReadFile(name, d, len);
  ASSERT(Open(d, len, f));
  NEW(keep, f.numGlyphs);
  FOR k := 0 TO f.numGlyphs - 1 DO keep[k] := k = g END;
  ASSERT(Sub.Subset(f, keep, "Small", NIL, s, slen, why));
  NEW(glyphs, 1); glyphs[0].name := NewName("a"); glyphs[0].gid := g
END Small;

(* A failure of a writer, with why *)
PROCEDURE Fails(ok: BOOLEAN; why, want, what: ARRAY OF CHAR);
BEGIN
  Check(~ok & (why = want), what);
  IF ok OR (why # want) THEN
    Out.String("  why: "); Out.String(why); Out.Ln
  END
END Fails;

PROCEDURE Failures;
  VAR f: OT.Font; s, out: OT.Bytes; slen, outLen, c: LONGINT;
    glyphs: PSF.Glyphs; enc: PSF.Encoding; why: ARRAY 128 OF CHAR;
    ok: BOOLEAN;
BEGIN
  Out.String("# failures"); Out.Ln;
  FOR c := 0 TO 255 DO enc[c] := NIL END;
  Small("../../test/fonts/PoloutTestSerif.otf", 1, f, s, slen, glyphs);
  why := "";
  ok := PSF.CidType3(f, s, slen, "Small", enc, glyphs, 1, out, outLen, why);
  Fails(ok, why, "a CFF font not CID-keyed", "CidType3 of a CFF font not CID-keyed");

  Small("../../test/fonts/PoloutTestSerifCid.otf", 1, f, s, slen, glyphs);
  why := "";
  ok := PSF.Type2(s, slen, "Small", enc, glyphs, 1, out, outLen, why);
  Fails(ok, why, "a CID-keyed CFF font", "Type2 of a CID-keyed CFF font");
  glyphs[0].gid := f.numGlyphs; why := "";
  ok := PSF.CidType3(f, s, slen, "Small", enc, glyphs, 1, out, outLen, why);
  Fails(ok, why, "a glyph not in the subset", "CidType3 of a glyph not in the subset");

  Small("../../test/fonts/PoloutTestSans.ttf", 1, f, s, slen, glyphs);
  why := "";
  ok := PSF.Type42(f, s, 11, "Small", enc, glyphs, 1, out, outLen, why);
  Fails(ok, why, "a TrueType subset's tables do not fit it", "Type42 of a subset cut short")
END Failures;

BEGIN
  failed := FALSE;
  Font("../../test/fonts/PoloutTestSans.ttf", "ps-sans.ps");
  Font("../../test/fonts/PoloutTestSerif.otf", "ps-serif.ps");
  Font("../../test/fonts/PoloutTestSerifCid.otf", "ps-cid.ps");
  Failures;
  IF failed THEN Out.String("FAILED"); Out.Ln END
END OpenTypePSTest.
