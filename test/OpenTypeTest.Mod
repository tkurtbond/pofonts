MODULE OpenTypeTest;
(* Tests of OpenType's reading layer (PLAN.md, Phases 1.3 and 2).

   Part 1 walks the test fonts (test/fonts) through the API: the table
   directory, head, maxp, hhea, OS/2, post, name and the PostScript
   name, cmap, glyphs, CFF's font name, the kern table, and GSUB and
   GPOS, script by script, feature, lookup and subtable, printed for
   OpenTypeTest.expected, which was checked against a reader written
   apart from this one (from the specification, in Python) and by
   hand against fontforge and HarfBuzz.

   Part 2 builds small fonts here, byte by byte, with what the test
   fonts do not have (cmap format 12, post formats 1, 2.5 and a cut
   format 2, short OS/2 tables, an Apple kern table, single
   substitutions, extension lookups, coverage and class definitions of
   both formats, pair adjustments of both formats; Phase 2's name
   tables of good and bad PostScript names, and bare CFF tables, one
   CID-keyed, for their names and CIDs), and every failure kind, and
   checks each value against what was built. *)

IMPORT Out, Files, OT := OpenType, Cff := OpenTypeCff;

CONST max = 8192;

VAR
  failed: BOOLEAN;
  (* the table being built (Part 2) *)
  t: ARRAY max OF CHAR; tn: LONGINT;
  (* the tables built *)
  tags: ARRAY 16 OF ARRAY 5 OF CHAR;
  bodies: ARRAY 16 OF OT.Bytes; lens: ARRAY 16 OF LONGINT; nt: LONGINT;
  (* the name records to build, by NR *)
  np: LONGINT;
  nPlat, nEnc, nId, nHi, nLen: ARRAY 8 OF LONGINT;
  nStr: ARRAY 8 OF ARRAY 80 OF CHAR;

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

PROCEDURE Int(v: LONGINT);
BEGIN Out.Int(v, 0)
END Int;

PROCEDURE SInt(v: LONGINT);
BEGIN Out.Char(" "); Out.Int(v, 0)
END SInt;

PROCEDURE Check(ok: BOOLEAN; what: ARRAY OF CHAR);
BEGIN
  IF ok THEN Out.String("ok   - ") ELSE Out.String("FAIL - "); failed := TRUE END;
  Out.String(what); Out.Ln
END Check;

PROCEDURE Eq(got, want: LONGINT; what: ARRAY OF CHAR);
BEGIN
  IF got = want THEN Out.String("ok   - ") ELSE Out.String("FAIL - "); failed := TRUE END;
  Out.String(what);
  IF got # want THEN Out.String(": got "); Int(got); Out.String(", want "); Int(want) END;
  Out.Ln
END Eq;

PROCEDURE StrEq(got, want, what: ARRAY OF CHAR);
BEGIN
  IF got = want THEN Out.String("ok   - ") ELSE Out.String("FAIL - "); failed := TRUE END;
  Out.String(what);
  IF got # want THEN Out.String(': got "'); Out.String(got);
    Out.String('", want "'); Out.String(want); Out.Char('"')
  END;
  Out.Ln
END StrEq;

(* Part 1: the test fonts *)

(* The glyph that the font's cmap subtable for platform p, encoding e,
   gives code u, -1 if it has none *)
PROCEDURE CmapFor(f: OT.Font; p, e, u: LONGINT): LONGINT;
  VAR i, pp, ee, o: LONGINT;
BEGIN
  FOR i := 0 TO f.cmapCount - 1 DO
    OT.CmapRecord(f, i, pp, ee, o);
    IF (pp = p) & (ee = e) THEN RETURN OT.CmapGlyph(f, o, u) END
  END;
  RETURN -1
END CmapFor;

PROCEDURE Directory(f: OT.Font);
  VAR i, o, n: LONGINT; tag: ARRAY 5 OF CHAR;
BEGIN
  Out.String("outlines "); Int(f.outlines); Out.String(" tables "); Int(f.nTables); Out.Ln;
  FOR i := 0 TO f.nTables - 1 DO
    OT.Entry(f, i, tag, o, n);
    Out.String(" "); Out.String(tag); SInt(o); SInt(n); Out.Ln
  END
END Directory;

PROCEDURE Tables(f: OT.Font);
  VAR e: OT.Error; n: LONGINT;
BEGIN
  ASSERT(OT.ReadHead(f, e) & OT.ReadMaxp(f, e) & OT.ReadHhea(f, e) & OT.ReadHmtx(f, n, e));
  Out.String("head "); Out.HexDigits(f.headVersion, 1); SInt(f.unitsPerEm);
  SInt(f.xMin); SInt(f.yMin); SInt(f.xMax); SInt(f.yMax); SInt(f.indexToLocFormat); Out.Ln;
  Out.String("maxp "); Int(f.numGlyphs); Out.Ln;
  Out.String("hhea "); Int(f.ascender); SInt(f.descender); SInt(f.lineGap);
  SInt(f.numHMetrics); Out.String(" hmtx "); Int(n); Out.Ln;
  ASSERT(OT.ReadOS2(f, e));
  Out.String("OS/2 "); Int(f.os2Len); SInt(f.os2Version); SInt(f.weightClass);
  SInt(f.fsType); SInt(f.typoAscender); SInt(f.typoDescender);
  SInt(f.xHeight); SInt(f.capHeight); Out.Ln;
  ASSERT(OT.ReadPost(f, e));
  Out.String("post "); Out.HexDigits(f.postFormat, 1); SInt(ENTIER(f.italicAngle * 65536.0 + 0.5));
  SInt(f.underlinePosition); SInt(f.underlineThickness); SInt(f.isFixedPitch);
  SInt(f.minMemType42); SInt(f.maxMemType42); SInt(f.postGlyphs); SInt(f.nPostStrs);
  IF f.postCut THEN Out.String(" cut") END;
  Out.Ln
END Tables;

(* The string of name record at o, n bytes, in ASCII if it is ASCII
   (UTF-16BE for platforms 0 and 3), else "-" *)
PROCEDURE NameString(f: OT.Font; p, o, n: LONGINT; VAR s: ARRAY OF CHAR);
  VAR i, k, c, step: LONGINT;
BEGIN
  IF p = 1 THEN step := 1 ELSE step := 2 END;
  i := 0; k := 0;
  WHILE (i + step <= n) & (k < 40) DO
    IF (step = 2) & (OT.U8(f, o + i) # 0) THEN COPY("-", s); RETURN END;
    c := OT.U8(f, o + i + step - 1);
    IF (c < 32) OR (c > 126) THEN COPY("-", s); RETURN END;
    s[k] := CHR(c); INC(k); INC(i, step)
  END;
  s[k] := 0X
END NameString;

PROCEDURE Names(f: OT.Font);
  VAR e: OT.Error; i, p, en, l, id, o, n: LONGINT; s: ARRAY 64 OF CHAR;
BEGIN
  ASSERT(OT.ReadName(f, e));
  Out.String("name "); Int(f.nameVersion); SInt(f.nameCount); Out.Ln;
  FOR i := 0 TO f.nameCount - 1 DO
    OT.NameRecord(f, i, p, en, l, id, o, n);
    NameString(f, p, o, n, s);
    Out.String(" "); Int(p); SInt(en); SInt(l); SInt(id); SInt(n);
    Out.Char(" "); Out.String(s); Out.Ln
  END;
  IF ~OT.PostScriptName(f, s) THEN s := "-" END;
  Out.String("psname "); Out.String(s); Out.Ln
END Names;

PROCEDURE Cmaps(f: OT.Font);
  VAR e: OT.Error; i, j, p, en, o, fmt: LONGINT;
    codes: ARRAY 9 OF LONGINT;
BEGIN
  codes[0] := 20H; codes[1] := 41H; codes[2] := 56H; codes[3] := 61H;
  codes[4] := 66H; codes[5] := 69H; codes[6] := 2014H; codes[7] := 0FB01H;
  codes[8] := 10000H;
  ASSERT(OT.ReadCmap(f, e));
  Out.String("cmap "); Int(f.cmapVersion); SInt(f.cmapCount); Out.Ln;
  FOR i := 0 TO f.cmapCount - 1 DO
    OT.CmapRecord(f, i, p, en, o); fmt := OT.CmapFormat(f, o);
    Out.String(" "); Int(p); SInt(en); SInt(fmt);
    IF fmt = 4 THEN SInt(OT.Cmap4Segments(f, o))
    ELSIF fmt = 12 THEN SInt(OT.Cmap12Groups(f, o))
    END;
    IF (fmt = 4) OR (fmt = 12) THEN
      Out.Char(":");
      FOR j := 0 TO LEN(codes) - 1 DO SInt(OT.CmapGlyph(f, o, codes[j])) END
    END;
    Out.Ln
  END
END Cmaps;

PROCEDURE Glyph(f: OT.Font; g: LONGINT);
  VAR s: ARRAY 64 OF CHAR; x0, y0, x1, y1, i, n: LONGINT; c: OT.Ints;
BEGIN
  OT.PostName(f, g, s); IF s = "" THEN s := "-" END;
  Out.String(" glyph "); Int(g); Out.Char(" "); Out.String(s);
  SInt(OT.Advance(f, g)); SInt(OT.Lsb(f, g));
  IF (f.outlines = OT.trueType) & OT.GlyfBox(f, g, x0, y0, x1, y1) THEN
    Out.String(" box"); SInt(x0); SInt(y0); SInt(x1); SInt(y1);
    OT.Components(f, g, c, n);
    IF n > 0 THEN
      Out.String(" of"); FOR i := 0 TO n - 1 DO SInt(c[i]) END
    END
  END;
  Out.Ln
END Glyph;

PROCEDURE Glyphs(f: OT.Font);
  VAR e: OT.Error; n, g, o: LONGINT; s: ARRAY 64 OF CHAR;
BEGIN
  IF f.outlines = OT.trueType THEN ASSERT(OT.ReadGlyf(f, n, e))
  ELSE
    ASSERT(OT.ReadCff(f, e) & (OT.CffOf(f) # NIL));
    Cff.FontName(OT.CffOf(f), s);
    Out.String("CFF name "); Out.String(s); Out.Ln
  END;
  FOR g := 0 TO 5 DO Glyph(f, g) END;
  Glyph(f, CmapFor(f, 3, 1, 41H));
  Glyph(f, f.numGlyphs - 1);
  IF f.outlines = OT.trueType THEN
    (* the first composite *)
    g := 0;
    LOOP
      IF g = f.numGlyphs THEN EXIT END;
      OT.GlyfData(f, g, o, n);
      IF (n >= 10) & (OT.S16(f, o) < 0) THEN Glyph(f, g); EXIT END;
      INC(g)
    END
  END
END Glyphs;

PROCEDURE Kerns(f: OT.Font);
  VAR e: OT.Error; o, v, len, cov, n, i, j, l, r, x: LONGINT;
BEGIN
  IF ~OT.ReadKern(f, e) THEN
    Out.String("kern none "); Int(e.kind); Out.Char(" "); Out.String(e.tag); Out.Ln;
    RETURN
  END;
  Out.String("kern "); Int(f.kernVersion); SInt(f.kernTables); SInt(f.kernLen); Out.Ln;
  o := OT.KernFirst(f);
  FOR i := 0 TO f.kernTables - 1 DO
    OT.KernSubtable(f, o, v, len, cov);
    Out.String(" subtable "); Int(v); SInt(len); SInt(cov);
    IF cov DIV 256 = 0 THEN
      n := OT.KernPairs(f, o); SInt(n); Out.Char(":");
      FOR j := 0 TO 2 DO
        IF j < n THEN OT.KernPair(f, o, j, l, r, x); SInt(l); SInt(r); SInt(x) END
      END;
      IF n > 0 THEN
        OT.KernPair(f, o, n - 1, l, r, x); Out.String(" .."); SInt(l); SInt(r); SInt(x);
        IF OT.KernPairValue(f, o, l, r, v) THEN Out.String(" found"); SInt(v) END
      END;
      IF ~OT.KernPairValue(f, o, 0, 0, v) THEN Out.String(" 0,0 none") END
    END;
    Out.Ln;
    INC(o, len)
  END
END Kerns;

PROCEDURE ValueRecord(f: OT.Font; v, r: LONGINT);
BEGIN
  Out.String(" ["); Int(OT.ValueField(f, v, r, OT.xPlacement));
  SInt(OT.ValueField(f, v, r, OT.yPlacement));
  SInt(OT.ValueField(f, v, r, OT.xAdvance));
  SInt(OT.ValueField(f, v, r, OT.yAdvance)); Out.Char("]")
END ValueRecord;

PROCEDURE Subtable(f: OT.Font; type, s: LONGINT);
  VAR fmt, cov, n, i, v1, v2, ps, g, r1, r2, cd1, cd2, n1, n2, set, l, k: LONGINT;
    gs, cs: OT.Ints;
BEGIN
  IF (type = 2) OR (type = 4) THEN
    fmt := OT.U16(f, s); cov := s + OT.U16(f, s + 2);
    Out.String(" format "); Int(fmt);
    IF OT.CoverageList(f, cov, gs, n) THEN
      Out.String(" coverage "); Int(OT.U16(f, cov)); SInt(n); Out.Char(":");
      FOR i := 0 TO n - 1 DO
        IF i < 5 THEN SInt(gs[i]) END;
        IF OT.CoverageIndex(f, cov, gs[i]) # i THEN Out.String(" (bad index)") END
      END
    END
  END;
  IF type = 4 THEN
    Out.String(" sets"); SInt(OT.LigatureSetCount(f, s));
    set := OT.LigatureSet(f, s, 0);
    FOR i := 0 TO OT.LigatureCount(f, set) - 1 DO
      l := OT.Ligature(f, set, i);
      Out.String(" lig"); SInt(OT.LigatureGlyph(f, l)); Out.String(" =");
      FOR k := 1 TO OT.LigatureComponents(f, l) - 1 DO SInt(OT.LigatureComponent(f, l, k)) END
    END
  ELSIF type = 2 THEN
    OT.PairFormats(f, s, fmt, v1, v2, cov);
    Out.String(" values"); SInt(v1); SInt(v2);
    IF fmt = 1 THEN
      Out.String(" sets"); SInt(OT.PairSetCount(f, s));
      ps := OT.PairSet(f, s, 0); n := OT.PairCount(f, ps);
      Out.String(" first"); SInt(n);
      IF n > 0 THEN
        OT.PairRecord(f, s, ps, 0, g, r1, r2); SInt(g);
        ValueRecord(f, v1, r1); ValueRecord(f, v2, r2)
      END
    ELSIF fmt = 2 THEN
      OT.PairClasses(f, s, cd1, cd2, n1, n2);
      Out.String(" classes"); SInt(n1); SInt(n2);
      Out.String(" defs"); SInt(OT.U16(f, cd1)); SInt(OT.U16(f, cd2));
      IF OT.ClassList(f, cd1, gs, cs, n) THEN SInt(n) END;
      IF OT.ClassList(f, cd2, gs, cs, n) THEN SInt(n) END
    END
  END;
  Out.Ln
END Subtable;

PROCEDURE Layout(f: OT.Font; tag: ARRAY OF CHAR);
  VAR e: OT.Error; v, sl, fl, ll, i, j, s, ls, ft, l, type, t, st, x, y: LONGINT;
    tg: ARRAY 5 OF CHAR;
BEGIN
  IF ~OT.Layout(f, tag, v, sl, fl, ll, e) THEN
    Out.String(tag); Out.String(" none "); Int(e.kind); Out.Char(" "); Out.String(e.tag); Out.Ln;
    RETURN
  END;
  Out.String(tag); Out.Char(" "); Out.HexDigits(v, 1);
  Out.String(" scripts"); SInt(OT.ScriptCount(f, sl));
  Out.String(" features"); SInt(OT.FeatureCount(f, fl));
  Out.String(" lookups"); SInt(OT.LookupCount(f, ll)); Out.Char(":");
  FOR i := 0 TO OT.ScriptCount(f, sl) - 1 DO
    OT.Script(f, sl, i, tg, s); Out.Char(" "); Out.String(tg)
  END;
  Out.Ln;
  FOR i := 0 TO OT.ScriptCount(f, sl) - 1 DO
    OT.Script(f, sl, i, tg, s);
    IF (tg = "DFLT") OR (tg = "latn") THEN
      Out.String(" script "); Out.String(tg);
      ls := OT.DefaultLangSys(f, s);
      IF ls >= 0 THEN
        Out.String(" default"); SInt(OT.RequiredFeature(f, ls)); Out.Char(":");
        FOR j := 0 TO OT.LangSysFeatureCount(f, ls) - 1 DO SInt(OT.LangSysFeature(f, ls, j)) END
      END;
      Out.String(" langsys"); SInt(OT.LangSysCount(f, s));
      FOR j := 0 TO OT.LangSysCount(f, s) - 1 DO
        OT.LangSys(f, s, j, tg, ls); Out.Char(" "); Out.String(tg);
        Out.String(" ("); Int(OT.RequiredFeature(f, ls)); Out.Char(":");
        FOR x := 0 TO OT.LangSysFeatureCount(f, ls) - 1 DO SInt(OT.LangSysFeature(f, ls, x)) END;
        Out.Char(")")
      END;
      Out.Ln
    END
  END;
  FOR i := 0 TO OT.FeatureCount(f, fl) - 1 DO
    OT.Feature(f, fl, i, tg, ft);
    Out.String(" feature "); Int(i); Out.Char(" "); Out.String(tg); Out.Char(":");
    FOR j := 0 TO OT.FeatureLookupCount(f, ft) - 1 DO SInt(OT.FeatureLookup(f, ft, j)) END;
    Out.Ln
  END;
  FOR i := 0 TO OT.LookupCount(f, ll) - 1 DO
    l := OT.Lookup(f, ll, i); type := OT.LookupType(f, l);
    Out.String(" lookup "); Int(i); SInt(type); SInt(OT.LookupFlag(f, l));
    SInt(OT.SubtableCount(f, l)); Out.Ln;
    FOR j := 0 TO OT.SubtableCount(f, l) - 1 DO
      st := OT.Subtable(f, l, j);
      Out.String("  sub "); Int(j); t := type;
      IF (tag = "GSUB") & (type = 7) OR (tag = "GPOS") & (type = 9) THEN
        IF OT.Extension(f, st, x, y) THEN Out.String(" ext"); SInt(x); t := x; st := y END
      END;
      Subtable(f, t, st)
    END
  END;
  ASSERT(~f.bad)
END Layout;

(* Each GPOS pair adjustment subtable's value for the pairs of the
   characters in s (pairs of letters, between spaces), with the kern
   table's *)
PROCEDURE Pairs(f: OT.Font; s: ARRAY OF CHAR);
  VAR e: OT.Error; v, sl, fl, ll, i, j, k, l, st, a, b, v1, r1, v2, r2, x, y,
    type, t: LONGINT;
BEGIN
  IF ~OT.Layout(f, "GPOS", v, sl, fl, ll, e) THEN ll := -1 END;
  i := 0;
  WHILE s[i] # 0X DO
    a := CmapFor(f, 3, 1, ORD(s[i])); b := CmapFor(f, 3, 1, ORD(s[i + 1]));
    Out.String("pair "); Out.Char(s[i]); Out.Char(s[i + 1]); SInt(a); SInt(b);
    FOR j := 0 TO OT.LookupCount(f, ll) - 1 DO
      l := OT.Lookup(f, ll, j); type := OT.LookupType(f, l);
      FOR k := 0 TO OT.SubtableCount(f, l) - 1 DO
        st := OT.Subtable(f, l, k); t := type;
        IF (type = 9) & OT.Extension(f, st, x, y) THEN t := x; st := y END;
        IF (t = 2) & OT.PairPos(f, st, a, b, v1, r1, v2, r2) THEN
          Out.String(" "); Int(j); Out.Char("."); Int(k); Out.Char("=");
          Int(OT.ValueField(f, v1, r1, OT.xAdvance))
        END
      END
    END;
    IF (f.kernTables > 0) & OT.KernPairValue(f, OT.KernFirst(f), a, b, x) THEN
      Out.String(" kern="); Int(x)
    END;
    Out.Ln;
    INC(i, 2); WHILE s[i] = " " DO INC(i) END
  END
END Pairs;

PROCEDURE TestFont(name: ARRAY OF CHAR);
  VAR d: OT.Bytes; len: LONGINT; f: OT.Font; e: OT.Error;
BEGIN
  Out.String("# "); Out.String(name); Out.Ln;
  ReadFile(name, d, len);
  NEW(f);
  IF ~OT.Open(f, d, len, e) THEN Out.String("not opened "); Int(e.kind); Out.Ln; RETURN END;
  Directory(f); Tables(f); Names(f); Cmaps(f); Glyphs(f); Kerns(f);
  Layout(f, "GSUB"); Layout(f, "GPOS");
  Pairs(f, "AV To VA LT Ta AT fi av Yo");
  Check(~f.bad, "no read outside the file")
END TestFont;

(* Part 2: fonts built here *)

PROCEDURE Begin;
BEGIN tn := 0
END Begin;

PROCEDURE B(v: LONGINT);
BEGIN t[tn] := CHR(v MOD 256); INC(tn)
END B;

PROCEDURE W(v: LONGINT);
BEGIN v := v MOD 65536; B(v DIV 256); B(v)
END W;

PROCEDURE L(v: LONGINT);
BEGIN v := v MOD 100000000H; W(v DIV 65536); W(v)
END L;

PROCEDURE Tg(s: ARRAY OF CHAR);
  VAR i: LONGINT;
BEGIN FOR i := 0 TO 3 DO B(ORD(s[i])) END
END Tg;

PROCEDURE Zeros(n: LONGINT);
BEGIN WHILE n > 0 DO B(0); DEC(n) END
END Zeros;

(* Patches the 16 or 32 bits at at to v *)
PROCEDURE PW(at, v: LONGINT);
  VAR k: LONGINT;
BEGIN k := tn; tn := at; W(v); tn := k
END PW;

PROCEDURE PL(at, v: LONGINT);
  VAR k: LONGINT;
BEGIN k := tn; tn := at; L(v); tn := k
END PL;

PROCEDURE Reset;
BEGIN nt := 0
END Reset;

(* The table built since Begin, as tag *)
PROCEDURE End(tag: ARRAY OF CHAR);
  VAR i: LONGINT;
BEGIN
  COPY(tag, tags[nt]); NEW(bodies[nt], tn + 1); lens[nt] := tn;
  FOR i := 0 TO tn - 1 DO bodies[nt][i] := t[i] END;
  INC(nt)
END End;

(* A font of the tables built since Reset, its sfnt version sfnt, in
   d[0 .. len-1], each table on four bytes *)
PROCEDURE Make(sfnt: LONGINT; VAR d: OT.Bytes; VAR len: LONGINT);
  VAR i, j, o: LONGINT;
BEGIN
  Begin;
  L(sfnt); W(nt); W(0); W(0); W(0);
  o := 12 + 16 * nt;
  FOR i := 0 TO nt - 1 DO
    Tg(tags[i]); L(0); L(o); L(lens[i]);
    o := o + (lens[i] + 3) DIV 4 * 4
  END;
  FOR i := 0 TO nt - 1 DO
    FOR j := 0 TO lens[i] - 1 DO B(ORD(bodies[i][j])) END;
    WHILE tn MOD 4 # 0 DO B(0) END
  END;
  len := tn; NEW(d, len + 1);
  FOR i := 0 TO len - 1 DO d[i] := t[i] END
END Make;

(* head, cut to n bytes *)
PROCEDURE Head(n: LONGINT);
BEGIN
  Begin;
  L(10000H); L(10000H); L(0); L(5F0F3CF5H); W(0); W(1000);
  Zeros(16);
  W(-50); W(-200); W(950); W(800);
  W(0); W(8); W(2); W(0); W(0);
  tn := n;
  End("head")
END Head;

PROCEDURE Metrics;
  VAR g: LONGINT;
BEGIN
  Begin; L(5000H); W(300); End("maxp");
  Begin; L(10000H); W(900); W(-250); W(30); Zeros(24); W(2); End("hhea");
  Begin; W(500); W(10); W(600); W(-20);
  FOR g := 2 TO 299 DO W(g) END;
  End("hmtx")
END Metrics;

(* OS/2 of version v, n bytes long *)
PROCEDURE OS2(v, n: LONGINT);
BEGIN
  Begin;
  W(v); W(0); W(700); W(5); W(8); Zeros(58); W(800); W(-200);
  Zeros(14); W(450); W(700); Zeros(6);
  tn := n;
  End("OS/2")
END OS2;

(* post of format fmt (10000H times its version) *)
PROCEDURE Post(fmt: LONGINT);
  VAR g: LONGINT;
BEGIN
  Begin;
  L(fmt); L(-819200); W(-100); W(50); L(1); L(2); L(3); L(4); L(5);
  IF fmt = 20000H THEN
    W(300); W(0); W(3); W(258); W(259); W(260);
    FOR g := 5 TO 299 DO W(0) END;
    B(5); Tg("alph"); B(ORD("a"));
    B(4); Tg("beta");
    B(9); B(ORD("g")); B(ORD("a")); B(ORD("m"))   (* cut short *)
  ELSIF fmt = 25000H THEN
    W(300); B(0); B(2); B(34);
    FOR g := 3 TO 9 DO B(0) END;
    B(-6);
    FOR g := 11 TO 299 DO B(0) END
  END;
  End("post")
END Post;

PROCEDURE Name;
BEGIN
  Begin;
  W(0); W(2); W(30);
  W(1); W(0); W(0); W(6); W(4); W(0);
  W(3); W(1); W(409H); W(6); W(8); W(4);
  Tg("Test");
  B(0); B(ORD("T")); B(0); B(ORD("e")); B(0); B(ORD("s")); B(0); B(ORD("t"));
  End("name")
END Name;

PROCEDURE Cmap;
  VAR a, b, o, n: LONGINT;
BEGIN
  Begin;
  W(0); W(2);
  W(3); W(1); a := tn; L(0);
  W(3); W(10); b := tn; L(0);
  PL(a, tn); o := tn;
  W(4); n := tn; W(0); W(0); W(6); W(4); W(1); W(2);
  W(22H); W(43H); W(0FFFFH);  W(0);
  W(20H); W(41H); W(0FFFFH);
  W(10 - 20H); W(5); W(1);
  W(0); W(4); W(0);
  W(100); W(0); W(102);
  PW(n, tn - o);
  PL(b, tn); o := tn;
  W(12); W(0); n := tn; L(0); L(0); L(2);
  L(41H); L(45H); L(200);
  L(1F600H); L(1F602H); L(290);
  PL(n, tn - o);
  End("cmap")
END Cmap;

PROCEDURE Kern(version: LONGINT);
BEGIN
  Begin;
  IF version = 0 THEN
    W(0); W(1);
    W(0); W(32); W(1);
    W(3); W(12); W(1); W(6);
    W(1); W(2); W(-50);  W(1); W(5); W(30);  W(3); W(2); W(-10)
  ELSE L(10000H); L(0)
  END;
  End("kern")
END Kern;

PROCEDURE Gsub;
  VAR sl, fl, ll, s0, a, b, c, sc, dl, f0, l0, lk, s1, s2, st, cv, x, set, y: LONGINT;
BEGIN
  Begin;
  L(10000H); sl := tn; W(0); fl := tn; W(0); ll := tn; W(0);
  (* scripts: latn, its default language system with features 0 and 1,
     and TRK with 1 required and 0 *)
  PW(sl, tn); s0 := tn; W(1); Tg("latn"); a := tn; W(0);
  PW(a, tn - s0); sc := tn; dl := tn; W(0); W(1); Tg("TRK "); b := tn; W(0);
  PW(dl, tn - sc); W(0); W(0FFFFH); W(2); W(0); W(1);
  PW(b, tn - sc); W(0); W(1); W(1); W(0);
  (* features: smcp, lookups 0 and 1; liga, lookup 2 *)
  PW(fl, tn); f0 := tn; W(2); Tg("smcp"); a := tn; W(0); Tg("liga"); b := tn; W(0);
  PW(a, tn - f0); W(0); W(2); W(0); W(1);
  PW(b, tn - f0); W(0); W(1); W(2);
  PW(ll, tn); l0 := tn; W(3); a := tn; W(0); b := tn; W(0); c := tn; W(0);
  (* lookup 0: single substitutions, format 1, 10 to 12 by -2 (a
     coverage of format 2), and format 2, 20 and 25 to 120 and 125, 30
     covered with no substitute *)
  PW(a, tn - l0); lk := tn; W(1); W(0); W(2); s1 := tn; W(0); s2 := tn; W(0);
  PW(s1, tn - lk); st := tn; W(1); cv := tn; W(0); W(-2);
  PW(cv, tn - st); W(2); W(1); W(10); W(12); W(0);
  PW(s2, tn - lk); st := tn; W(2); cv := tn; W(0); W(2); W(120); W(125);
  PW(cv, tn - st); W(1); W(3); W(20); W(25); W(30);
  (* lookup 1: an extension of a single substitution, 5 to 8 *)
  PW(b, tn - l0); lk := tn; W(7); W(8); W(1); s1 := tn; W(0);
  PW(s1, tn - lk); st := tn; W(1); W(1); x := tn; L(0);
  PL(x, tn - st); st := tn; W(1); cv := tn; W(0); W(3);
  PW(cv, tn - st); W(1); W(1); W(5);
  (* lookup 2: ligatures, 70 71 to 90, 70 72 73 to 91, 71 71 to 92 *)
  PW(c, tn - l0); lk := tn; W(4); W(0); W(1); s1 := tn; W(0);
  PW(s1, tn - lk); st := tn; W(1); cv := tn; W(0); W(2); a := tn; W(0); b := tn; W(0);
  PW(cv, tn - st); W(1); W(2); W(70); W(71);
  PW(a, tn - st); set := tn; W(2); x := tn; W(0); y := tn; W(0);
  PW(x, tn - set); W(90); W(2); W(71);
  PW(y, tn - set); W(91); W(3); W(72); W(73);
  PW(b, tn - st); set := tn; W(1); x := tn; W(0);
  PW(x, tn - set); W(92); W(2); W(71);
  End("GSUB")
END Gsub;

PROCEDURE Gpos;
  VAR sl, fl, ll, s0, a, b, sc, dl, f0, l0, lk, s1, s2, st, cv, p, q, c1, c2, x: LONGINT;
BEGIN
  Begin;
  L(10000H); sl := tn; W(0); fl := tn; W(0); ll := tn; W(0);
  PW(sl, tn); s0 := tn; W(1); Tg("DFLT"); a := tn; W(0);
  PW(a, tn - s0); sc := tn; dl := tn; W(0); W(0);
  PW(dl, tn - sc); W(0); W(0FFFFH); W(1); W(0);
  PW(fl, tn); f0 := tn; W(1); Tg("kern"); a := tn; W(0);
  PW(a, tn - f0); W(0); W(2); W(0); W(1);
  PW(ll, tn); l0 := tn; W(2); a := tn; W(0); b := tn; W(0);
  PW(a, tn - l0); lk := tn; W(2); W(0); W(2); s1 := tn; W(0); s2 := tn; W(0);
  (* format 1: first values xPlacement and xAdvance, second yPlacement;
     40 45 (3 -40) (7), 40 47 (0 -20) (0), 41 45 (1 -5) (2) *)
  PW(s1, tn - lk); st := tn; W(1); cv := tn; W(0); W(5); W(2); W(2); p := tn; W(0); q := tn; W(0);
  PW(cv, tn - st); W(1); W(2); W(40); W(41);
  PW(p, tn - st); W(2); W(45); W(3); W(-40); W(7); W(47); W(0); W(-20); W(0);
  PW(q, tn - st); W(1); W(45); W(1); W(-5); W(2);
  (* format 2: xAdvance; coverage 40 41 and 50 (format 2); first
     classes 40 1, 41 0, 42 1 (format 1); second 45 46 1, 47 2 (format
     2); class 0 by 0 1 2 gives 0 -1 -2, class 1 -10 -11 -12 *)
  PW(s2, tn - lk); st := tn; W(2); cv := tn; W(0); W(4); W(0); c1 := tn; W(0); c2 := tn; W(0);
  W(2); W(3);
  W(0); W(-1); W(-2); W(-10); W(-11); W(-12);
  PW(cv, tn - st); W(2); W(2); W(40); W(41); W(0); W(50); W(50); W(2);
  PW(c1, tn - st); W(1); W(40); W(3); W(1); W(0); W(1);
  PW(c2, tn - st); W(2); W(2); W(45); W(46); W(1); W(47); W(47); W(2);
  (* lookup 1: an extension of a pair adjustment, 60 61 by -100 *)
  PW(b, tn - l0); lk := tn; W(9); W(0); W(1); s1 := tn; W(0);
  PW(s1, tn - lk); st := tn; W(1); W(2); x := tn; L(0);
  PL(x, tn - st); st := tn; W(1); cv := tn; W(0); W(4); W(0); W(1); p := tn; W(0);
  PW(cv, tn - st); W(1); W(1); W(60);
  PW(p, tn - st); W(1); W(61); W(-100);
  End("GPOS")
END Gpos;

(* The font built with post of format post, OS/2 of version os2 and
   length os2Len, kern of version kern *)
PROCEDURE Built(post, os2, os2Len, kern: LONGINT; VAR f: OT.Font);
  VAR d: OT.Bytes; len: LONGINT; e: OT.Error;
BEGIN
  Reset;
  Head(54); Metrics; OS2(os2, os2Len); Post(post); Name; Cmap; Kern(kern); Gsub; Gpos;
  Make(10000H, d, len);
  NEW(f); ASSERT(OT.Open(f, d, len, e))
END Built;

PROCEDURE TestReaders;
  VAR f: OT.Font; d: OT.Bytes; e: OT.Error; i: LONGINT;
BEGIN
  Out.String("# checked reads"); Out.Ln;
  NEW(d, 9);
  d[0] := 0FFX; d[1] := 0FEX; d[2] := 0FFX; d[3] := 0FFX; d[4] := 0FFX; d[5] := 0FEX;
  d[6] := "a"; d[7] := "b"; d[8] := "c";
  NEW(f); Check(~OT.Open(f, d, 9, e) & (e.kind = OT.noOffsetTable), "9 bytes: noOffsetTable");
  Eq(OT.U8(f, 0), 255, "U8"); Eq(OT.S8(f, 0), -1, "S8");
  Eq(OT.U16(f, 0), 0FFFEH, "U16"); Eq(OT.S16(f, 0), -2, "S16");
  Eq(OT.U32(f, 2), 0FFFFFFFEH, "U32"); Eq(OT.S32(f, 2), -2, "S32");
  Check(OT.IsTag(f, 6, "abc") = FALSE, "IsTag past the end");
  Check(f.bad & (f.badAt = 6), "bad at 6");
  i := OT.U16(f, 0);
  Check(f.bad & (f.badAt = 6), "the first bad read is kept")
END TestReaders;

PROCEDURE TestFailures;
  VAR f: OT.Font; d: OT.Bytes; len, n: LONGINT; e: OT.Error;
BEGIN
  Out.String("# failures"); Out.Ln;
  Reset; Make(74746366H, d, len);
  NEW(f); Check(~OT.Open(f, d, len, e) & (e.kind = OT.collection) & (e.tag = "ttcf"), "ttcf: collection");
  Reset; Make(774F4646H, d, len);
  NEW(f); Check(~OT.Open(f, d, len, e) & (e.kind = OT.unknownType), "wOFF: unknownType");
  StrEq(e.tag, "wOFF", "its tag");
  Reset; Head(54); Make(74727565H, d, len);
  NEW(f); Check(OT.Open(f, d, len, e) & (e.kind = OT.ok) & (f.outlines = OT.trueType), "true: TrueType");
  Check(~OT.ReadMaxp(f, e) & (e.kind = OT.noTable) & (e.tag = "maxp"), "no maxp: noTable maxp");
  Check(~OT.ReadGlyf(f, n, e) & (e.kind = OT.noTable) & (e.tag = "loca"), "no loca: noTable loca");
  Check(~OT.ReadCff(f, e) & (e.kind = OT.noTable) & (e.tag = "CFF "), "no CFF: noTable CFF");
  Check(~OT.ReadKern(f, e) & (e.kind = OT.noTable) & (e.tag = "kern"), "no kern: noTable kern");
  Check(~f.bad, "not bad");
  (* a directory of two empty tables, with three entries *)
  Reset; Begin; End("aaaa"); Begin; End("bbbb"); Make(10000H, d, len);
  d[5] := 3X;
  NEW(f); Check(~OT.Open(f, d, len, e) & (e.kind = OT.shortDirectory), "three entries in two: shortDirectory");
  Eq(e.index, 2, "its index"); Eq(e.offset, 44, "its offset");
  (* head longer than the file *)
  Reset; Head(54); Make(10000H, d, len);
  d[12 + 15] := CHR(ORD(d[12 + 15]) + 3);
  NEW(f); Check(~OT.Open(f, d, len, e) & (e.kind = OT.tableOutside) & (e.tag = "head"), "head past the end: tableOutside head");
  Eq(e.index, 0, "its index"); Eq(e.offset, 28, "its offset");
  (* head cut short, at the end of the file *)
  Reset; Head(20); Make(10000H, d, len);
  NEW(f); Check(OT.Open(f, d, len, e), "head of 20 bytes opened");
  Check(~OT.ReadHead(f, e) & (e.kind = OT.pastEnd) & (e.tag = "head"), "head of 20 bytes: pastEnd head");
  Eq(e.offset, 28 + 36, "its offset");
  Eq(f.unitsPerEm, 1000, "unitsPerEm, which it has");
  (* a CFF table that is not one *)
  Reset; Begin; L(0); L(0); End("CFF "); Make(4F54544FH, d, len);
  NEW(f); Check(OT.Open(f, d, len, e) & (f.outlines = OT.cff), "OTTO: CFF");
  Check(~OT.ReadCff(f, e) & (e.kind = OT.badCff) & (e.text # "") & (OT.CffOf(f) = NIL), "a bad CFF: badCff");
  Out.String("  why: "); Out.String(e.text); Out.Ln;
  Reset; Make(10000H, d, len);
  NEW(f); Check(~OT.Open(f, d, 11, e) & (e.kind = OT.noOffsetTable), "11 bytes: noOffsetTable")
END TestFailures;

PROCEDURE TestTables;
  VAR f: OT.Font; e: OT.Error; n, p, en, l, id, o, s, end, delta, range, at, g: LONGINT;
    str: ARRAY 64 OF CHAR;
BEGIN
  Out.String("# tables"); Out.Ln;
  Built(30000H, 2, 96, 0, f);
  Eq(f.nTables, 11, "tables");
  Check(OT.Has(f, "GPOS") & ~OT.Has(f, "glyf"), "Has");
  Check(OT.ReadHead(f, e), "head");
  Eq(f.headVersion, 10000H, "head version"); Eq(f.unitsPerEm, 1000, "unitsPerEm");
  Eq(f.xMin, -50, "xMin"); Eq(f.yMin, -200, "yMin"); Eq(f.xMax, 950, "xMax"); Eq(f.yMax, 800, "yMax");
  Eq(f.indexToLocFormat, 0, "indexToLocFormat");
  Check(OT.ReadMaxp(f, e), "maxp"); Eq(f.numGlyphs, 300, "numGlyphs");
  Check(OT.ReadHhea(f, e), "hhea");
  Eq(f.ascender, 900, "ascender"); Eq(f.descender, -250, "descender");
  Eq(f.lineGap, 30, "lineGap"); Eq(f.numHMetrics, 2, "numHMetrics");
  Eq(OT.Advance(f, 0), 0, "no advance before hmtx");
  Check(OT.ReadHmtx(f, n, e), "hmtx"); Eq(n, 604, "its length");
  Eq(OT.Advance(f, 0), 500, "advance 0"); Eq(OT.Advance(f, 5), 600, "advance 5, the last's");
  Eq(OT.Advance(f, 300), 0, "advance past numGlyphs");
  Eq(OT.Lsb(f, 1), -20, "lsb 1"); Eq(OT.Lsb(f, 5), 5, "lsb 5"); Eq(OT.Lsb(f, 299), 299, "lsb 299");
  Check(OT.ReadOS2(f, e), "OS/2 version 2");
  Eq(f.os2Len, 96, "its length"); Eq(f.os2Version, 2, "version"); Eq(f.weightClass, 700, "weightClass");
  Eq(f.fsType, 8, "fsType"); Eq(f.typoAscender, 800, "typoAscender"); Eq(f.typoDescender, -200, "typoDescender");
  Eq(f.xHeight, 450, "xHeight"); Eq(f.capHeight, 700, "capHeight");
  Check(OT.ReadPost(f, e), "post format 3");
  Eq(f.postFormat, 30000H, "its format"); Check(f.italicAngle = -12.5, "italicAngle");
  Eq(f.underlinePosition, -100, "underlinePosition"); Eq(f.underlineThickness, 50, "underlineThickness");
  Eq(f.isFixedPitch, 1, "isFixedPitch"); Eq(f.minMemType42, 2, "minMemType42"); Eq(f.maxMemType42, 3, "maxMemType42");
  OT.PostName(f, 3, str); StrEq(str, "", "format 3 has no names");
  Check(OT.ReadName(f, e), "name");
  Eq(f.nameVersion, 0, "version"); Eq(f.nameCount, 2, "count");
  OT.NameRecord(f, 0, p, en, l, id, o, n);
  Check((p = 1) & (en = 0) & (l = 0) & (id = 6) & (n = 4), "record 0");
  Check(OT.IsTag(f, o, "Test"), "its string");
  OT.NameRecord(f, 1, p, en, l, id, o, n);
  Check((p = 3) & (en = 1) & (l = 409H) & (id = 6) & (n = 8), "record 1");
  Check((OT.U16(f, o) = ORD("T")) & (OT.U16(f, o + 6) = ORD("t")), "its string");
  Check(OT.ReadCmap(f, e), "cmap");
  Eq(f.cmapVersion, 0, "version"); Eq(f.cmapCount, 2, "count");
  OT.CmapRecord(f, 0, p, en, o);
  Check((p = 3) & (en = 1) & (OT.CmapFormat(f, o) = 4), "record 0, format 4");
  Eq(OT.Cmap4Segments(f, o), 3, "segments");
  OT.Cmap4Segment(f, o, 3, 1, s, end, delta, range, at);
  Check((s = 41H) & (end = 43H) & (delta = 5) & (range = 4), "segment 1");
  Eq(OT.CmapGlyph(f, o, 1FH), 0, "1F"); Eq(OT.CmapGlyph(f, o, 20H), 10, "20, by delta");
  Eq(OT.CmapGlyph(f, o, 22H), 12, "22"); Eq(OT.CmapGlyph(f, o, 23H), 0, "23, between");
  Eq(OT.CmapGlyph(f, o, 41H), 105, "41, by range"); Eq(OT.CmapGlyph(f, o, 42H), 0, "42, 0 in range");
  Eq(OT.CmapGlyph(f, o, 43H), 107, "43"); Eq(OT.CmapGlyph(f, o, 0FFFFH), 0, "FFFF");
  Eq(OT.CmapGlyph(f, o, 10000H), 0, "10000, past format 4");
  OT.CmapRecord(f, 1, p, en, o);
  Check((p = 3) & (en = 10) & (OT.CmapFormat(f, o) = 12), "record 1, format 12");
  Eq(OT.Cmap12Groups(f, o), 2, "groups");
  OT.Cmap12Group(f, o, 1, s, end, g);
  Check((s = 1F600H) & (end = 1F602H) & (g = 290), "group 1");
  Eq(OT.CmapGlyph(f, o, 40H), 0, "40"); Eq(OT.CmapGlyph(f, o, 43H), 202, "43");
  Eq(OT.CmapGlyph(f, o, 1F601H), 291, "1F601"); Eq(OT.CmapGlyph(f, o, 1F603H), 0, "1F603");
  Eq(OT.CmapGlyph(f, o, -1), 0, "-1");
  Check(OT.ReadKern(f, e), "kern");
  Eq(f.kernVersion, 0, "version"); Eq(f.kernTables, 1, "subtables");
  o := OT.KernFirst(f); OT.KernSubtable(f, o, s, l, p);
  Check((s = 0) & (l = 32) & (p = 1), "its subtable"); Eq(OT.KernPairs(f, o), 3, "its pairs");
  OT.KernPair(f, o, 2, s, end, g); Check((s = 3) & (end = 2) & (g = -10), "pair 2");
  Check(OT.KernPairValue(f, o, 1, 5, g) & (g = 30), "1 5: 30");
  Check(OT.KernPairValue(f, o, 1, 2, g) & (g = -50), "1 2: -50");
  Check(OT.KernPairValue(f, o, 3, 2, g) & (g = -10), "3 2: -10");
  Check(~OT.KernPairValue(f, o, 2, 1, g) & (g = 0), "2 1: none");
  Check(~f.bad, "not bad");

  Built(20000H, 1, 86, 1, f);
  Check(OT.ReadOS2(f, e), "OS/2 version 1");
  Check((f.os2Len = 86) & (f.os2Version = 1) & (f.weightClass = 700), "its fields");
  Check((f.xHeight = 0) & (f.capHeight = 0), "no xHeight nor capHeight");
  Check(OT.ReadKern(f, e) & (f.kernVersion = 1) & (f.kernTables = 0), "Apple's kern: no subtables");
  Check(OT.ReadPost(f, e), "post format 2");
  Check((f.postGlyphs = 300) & (f.nPostStrs = 2) & f.postCut, "two names and one cut");
  OT.PostName(f, 0, str); StrEq(str, ".notdef", "glyph 0");
  OT.PostName(f, 1, str); StrEq(str, "space", "glyph 1");
  OT.PostName(f, 2, str); StrEq(str, "alpha", "glyph 2");
  OT.PostName(f, 3, str); StrEq(str, "beta", "glyph 3");
  OT.PostName(f, 4, str); StrEq(str, "", "glyph 4, the cut name");
  Eq(OT.PostIndex(f, 4), 260, "its index");
  OT.PostName(f, 300, str); StrEq(str, "", "glyph 300");
  Check(~f.bad, "not bad");

  Built(25000H, 3, 4, 0, f);
  Check(OT.ReadOS2(f, e), "OS/2 of 4 bytes");
  Check((f.os2Len = 4) & (f.os2Version = 3) & (f.weightClass = 0) & (f.typoAscender = 0), "its version only");
  Check(OT.ReadPost(f, e) & (f.postGlyphs = 300), "post format 2.5");
  OT.PostName(f, 0, str); StrEq(str, ".notdef", "glyph 0");
  OT.PostName(f, 1, str); StrEq(str, "space", "glyph 1, by 2");
  OT.PostName(f, 2, str); StrEq(str, "A", "glyph 2, by 34");
  OT.PostName(f, 5, str); StrEq(str, "quotedbl", "glyph 5, by 0");
  OT.PostName(f, 10, str); StrEq(str, "exclam", "glyph 10, by -6");
  Eq(OT.PostIndex(f, 299), 299, "glyph 299's index");
  OT.PostName(f, 299, str); StrEq(str, "", "glyph 299, past the Macintosh names");
  Check(~f.bad, "not bad");

  Built(10000H, 2, 96, 0, f);
  Check(OT.ReadPost(f, e) & (f.postGlyphs = 0), "post format 1");
  OT.PostName(f, 3, str); StrEq(str, "space", "glyph 3");
  OT.PostName(f, 257, str); StrEq(str, "dcroat", "glyph 257");
  OT.PostName(f, 258, str); StrEq(str, "", "glyph 258");
  OT.MacName(36, str); StrEq(str, "A", "MacName 36");
  Check(~f.bad, "not bad")
END TestTables;

PROCEDURE TestGsub;
  VAR f: OT.Font; e: OT.Error; v, sl, fl, ll, s, ls, ft, l, st, x, y, fmt, cov, n, set, lg: LONGINT;
    tg: ARRAY 5 OF CHAR; gs: OT.Ints;
BEGIN
  Out.String("# GSUB"); Out.Ln;
  Built(30000H, 2, 96, 0, f);
  Check(~OT.Layout(f, "JSTF", v, sl, fl, ll, e) & (e.kind = OT.noTable) & (e.tag = "JSTF"), "no JSTF");
  Check(OT.Layout(f, "GSUB", v, sl, fl, ll, e) & (v = 10000H), "GSUB");
  Eq(OT.ScriptCount(f, sl), 1, "scripts");
  OT.Script(f, sl, 0, tg, s); StrEq(tg, "latn", "script 0");
  ls := OT.DefaultLangSys(f, s);
  Check(ls >= 0, "its default language system");
  Eq(OT.RequiredFeature(f, ls), -1, "no required feature");
  Check((OT.LangSysFeatureCount(f, ls) = 2) & (OT.LangSysFeature(f, ls, 0) = 0)
    & (OT.LangSysFeature(f, ls, 1) = 1), "features 0 and 1");
  Eq(OT.LangSysCount(f, s), 1, "language systems");
  OT.LangSys(f, s, 0, tg, ls); StrEq(tg, "TRK ", "language system 0");
  Eq(OT.RequiredFeature(f, ls), 1, "its required feature");
  Check((OT.LangSysFeatureCount(f, ls) = 1) & (OT.LangSysFeature(f, ls, 0) = 0), "and feature 0");
  Eq(OT.FeatureCount(f, fl), 2, "features");
  OT.Feature(f, fl, 1, tg, ft); StrEq(tg, "liga", "feature 1");
  Check((OT.FeatureLookupCount(f, ft) = 1) & (OT.FeatureLookup(f, ft, 0) = 2), "its lookup 2");
  Eq(OT.LookupCount(f, ll), 3, "lookups");
  l := OT.Lookup(f, ll, 0);
  Check((OT.LookupType(f, l) = 1) & (OT.LookupFlag(f, l) = 0) & (OT.SubtableCount(f, l) = 2), "lookup 0");
  st := OT.Subtable(f, l, 0);
  OT.SingleFormat(f, st, fmt, cov, n);
  Check((fmt = 1) & (n = 0FFFEH), "format 1, its delta as stored");
  Eq(OT.SingleSubst(f, st, 10), 8, "10 by -2"); Eq(OT.SingleSubst(f, st, 12), 10, "12 by -2");
  Eq(OT.SingleSubst(f, st, 13), -1, "13, not covered");
  Eq(OT.CoverageIndex(f, cov, 11), 1, "11's coverage index");
  OT.Covered(f, cov, gs, n); Check((n = 3) & (gs[0] = 10) & (gs[2] = 12), "Covered");
  st := OT.Subtable(f, l, 1);
  OT.SingleFormat(f, st, fmt, cov, n);
  Check((fmt = 2) & (n = 2), "format 2, two substitutes");
  Eq(OT.SingleSubstAt(f, st, 1), 125, "substitute 1");
  Eq(OT.SingleSubst(f, st, 20), 120, "20"); Eq(OT.SingleSubst(f, st, 25), 125, "25");
  Eq(OT.SingleSubst(f, st, 30), -1, "30, covered with none");
  Eq(OT.SingleSubst(f, st, 21), -1, "21, not covered");
  l := OT.Lookup(f, ll, 1);
  Check((OT.LookupType(f, l) = 7) & (OT.LookupFlag(f, l) = 8), "lookup 1, an extension");
  st := OT.Subtable(f, l, 0);
  Check(OT.Extension(f, st, x, y) & (x = 1), "of type 1");
  Eq(OT.SingleSubst(f, y, 5), 8, "5 by 3");
  Check(~OT.Extension(f, OT.Subtable(f, OT.Lookup(f, ll, 0), 1), x, y) & (x = 0) & (y = -1),
    "a format 2 subtable is no extension");
  l := OT.Lookup(f, ll, 2);
  Check(OT.LookupType(f, l) = 4, "lookup 2, ligatures");
  st := OT.Subtable(f, l, 0);
  OT.LigatureFormat(f, st, fmt, cov);
  Check((fmt = 1) & (OT.LigatureSetCount(f, st) = 2), "format 1, two sets");
  set := OT.LigatureSet(f, st, 0);
  Eq(OT.LigatureCount(f, set), 2, "set 0's ligatures");
  lg := OT.Ligature(f, set, 1);
  Check((OT.LigatureGlyph(f, lg) = 91) & (OT.LigatureComponents(f, lg) = 3)
    & (OT.LigatureComponent(f, lg, 1) = 72) & (OT.LigatureComponent(f, lg, 2) = 73), "70 72 73 to 91");
  set := OT.LigatureSet(f, st, 1);
  lg := OT.Ligature(f, set, 0);
  Check((OT.LigatureCount(f, set) = 1) & (OT.LigatureGlyph(f, lg) = 92)
    & (OT.LigatureComponent(f, lg, 1) = 71), "71 71 to 92");
  Check(~f.bad, "not bad")
END TestGsub;

PROCEDURE TestGpos;
  VAR f: OT.Font; e: OT.Error; v, sl, fl, ll, l, st, x, y, fmt, v1, v2, cov, n, ps, g, r1, r2,
    cd1, cd2, n1, n2, s, end, c: LONGINT;
    gs, cs: OT.Ints;
BEGIN
  Out.String("# GPOS"); Out.Ln;
  Eq(OT.ValueSize(0), 0, "ValueSize 0"); Eq(OT.ValueSize(5), 4, "ValueSize 5");
  Eq(OT.ValueSize(0FH), 8, "ValueSize F"); Eq(OT.ValueSize(0FFH), 16, "ValueSize FF");
  Built(30000H, 2, 96, 0, f);
  Check(OT.Layout(f, "GPOS", v, sl, fl, ll, e), "GPOS");
  l := OT.Lookup(f, ll, 0);
  Check((OT.LookupType(f, l) = 2) & (OT.SubtableCount(f, l) = 2), "lookup 0");
  st := OT.Subtable(f, l, 0);
  OT.PairFormats(f, st, fmt, v1, v2, cov);
  Check((fmt = 1) & (v1 = 5) & (v2 = 2), "format 1, values 5 and 2");
  Eq(OT.PairSetCount(f, st), 2, "pair sets");
  ps := OT.PairSet(f, st, 0);
  Eq(OT.PairCount(f, ps), 2, "set 0's pairs");
  OT.PairRecord(f, st, ps, 1, g, r1, r2);
  Check((g = 47) & (OT.ValueField(f, v1, r1, OT.xAdvance) = -20), "pair 1: 47, -20");
  Check(OT.PairPos(f, st, 40, 45, v1, r1, v2, r2), "40 45");
  Check((OT.ValueField(f, v1, r1, OT.xPlacement) = 3) & (OT.ValueField(f, v1, r1, OT.xAdvance) = -40)
    & (OT.ValueField(f, v1, r1, OT.yPlacement) = 0) & (OT.ValueField(f, v1, r1, OT.yAdvance) = 0)
    & (OT.ValueField(f, v2, r2, OT.yPlacement) = 7) & (OT.ValueField(f, v2, r2, OT.xAdvance) = 0),
    "its values");
  Check(OT.PairPos(f, st, 41, 45, v1, r1, v2, r2) & (OT.ValueField(f, v1, r1, OT.xAdvance) = -5)
    & (OT.ValueField(f, v2, r2, OT.yPlacement) = 2), "41 45");
  Check(~OT.PairPos(f, st, 40, 46, v1, r1, v2, r2) & (r1 = -1) & (r2 = -1), "40 46: none");
  Check(~OT.PairPos(f, st, 42, 45, v1, r1, v2, r2), "42 45: not covered");
  st := OT.Subtable(f, l, 1);
  OT.PairFormats(f, st, fmt, v1, v2, cov);
  Check((fmt = 2) & (v1 = 4) & (v2 = 0), "format 2, values 4 and 0");
  OT.PairClasses(f, st, cd1, cd2, n1, n2);
  Check((n1 = 2) & (n2 = 3), "2 by 3 classes");
  Eq(OT.ClassOf(f, cd1, 40), 1, "40's class"); Eq(OT.ClassOf(f, cd1, 41), 0, "41's");
  Eq(OT.ClassOf(f, cd1, 42), 1, "42's"); Eq(OT.ClassOf(f, cd1, 43), 0, "43's, past format 1's");
  Eq(OT.ClassOf(f, cd2, 46), 1, "46's"); Eq(OT.ClassOf(f, cd2, 47), 2, "47's");
  Eq(OT.ClassOf(f, cd2, 48), 0, "48's, past format 2's");
  Eq(OT.ClassRanges(f, cd2), 2, "ranges"); OT.ClassRange(f, cd2, 1, s, end, c);
  Check((s = 47) & (end = 47) & (c = 2), "range 1");
  Check(OT.ClassList(f, cd1, gs, cs, n) & (n = 3) & (gs[1] = 41) & (cs[1] = 0) & (gs[2] = 42) & (cs[2] = 1),
    "ClassList, format 1");
  Check(OT.ClassList(f, cd2, gs, cs, n) & (n = 3) & (gs[1] = 46) & (cs[1] = 1) & (gs[2] = 47) & (cs[2] = 2),
    "ClassList, format 2");
  Eq(OT.CoverageIndex(f, cov, 50), 2, "50's coverage index"); Eq(OT.CoverageIndex(f, cov, 42), -1, "42's");
  OT.Covered(f, cov, gs, n); Check((n = 3) & (gs[1] = 41) & (gs[2] = 50), "Covered");
  Check(OT.CoverageList(f, cov, gs, n) & (n = 3) & (gs[1] = 41) & (gs[2] = 50), "CoverageList");
  OT.ClassPairValue(f, st, 1, 2, r1, r2); Eq(OT.ValueField(f, v1, r1, OT.xAdvance), -12, "class 1 by 2");
  Check(OT.PairPos(f, st, 40, 45, v1, r1, v2, r2) & (OT.ValueField(f, v1, r1, OT.xAdvance) = -11), "40 45: -11");
  Check(OT.PairPos(f, st, 41, 47, v1, r1, v2, r2) & (OT.ValueField(f, v1, r1, OT.xAdvance) = -2), "41 47: -2");
  Check(OT.PairPos(f, st, 50, 99, v1, r1, v2, r2) & (OT.ValueField(f, v1, r1, OT.xAdvance) = 0), "50 99: classes 0 0");
  Check(~OT.PairPos(f, st, 42, 45, v1, r1, v2, r2), "42 45: not covered");
  l := OT.Lookup(f, ll, 1);
  Check(OT.LookupType(f, l) = 9, "lookup 1, an extension");
  Check(OT.Extension(f, OT.Subtable(f, l, 0), x, y) & (x = 2), "of type 2");
  Check(OT.PairPos(f, y, 60, 61, v1, r1, v2, r2) & (OT.ValueField(f, v1, r1, OT.xAdvance) = -100), "60 61: -100");
  Check(~f.bad, "not bad")
END TestGpos;

PROCEDURE NameBegin;
BEGIN np := 0
END NameBegin;

(* A record of platform p, encoding e, name ID id and string s: in
   bytes on platform 1, else in UTF-16BE with hi the high byte of its
   first character; of length n, if n >= 0, not its string's *)
PROCEDURE NR(p, e, id, hi, n: LONGINT; s: ARRAY OF CHAR);
BEGIN
  nPlat[np] := p; nEnc[np] := e; nId[np] := id; nHi[np] := hi; nLen[np] := n;
  COPY(s, nStr[np]); INC(np)
END NR;

(* A name table of the records added by NR since NameBegin *)
PROCEDURE NameTable;
  VAR i, k, o, n: LONGINT;
BEGIN
  Begin;
  W(0); W(np); W(6 + 12 * np);
  o := 0;
  FOR i := 0 TO np - 1 DO
    n := 0; WHILE nStr[i][n] # 0X DO INC(n) END;
    IF nPlat[i] # 1 THEN n := 2 * n END;
    W(nPlat[i]); W(nEnc[i]); W(0); W(nId[i]);
    IF nLen[i] >= 0 THEN W(nLen[i]) ELSE W(n) END;
    W(o); INC(o, n)
  END;
  FOR i := 0 TO np - 1 DO
    k := 0;
    WHILE nStr[i][k] # 0X DO
      IF nPlat[i] # 1 THEN
        IF k = 0 THEN B(nHi[i]) ELSE B(0) END
      END;
      B(ORD(nStr[i][k])); INC(k)
    END
  END;
  End("name")
END NameTable;

(* The PostScript name of a font of head and the name table of the
   records added since NameBegin, into s; what PostScriptName says *)
PROCEDURE PsName(VAR s: ARRAY OF CHAR): BOOLEAN;
  VAR f: OT.Font; d: OT.Bytes; len: LONGINT; e: OT.Error; ok: BOOLEAN;
BEGIN
  Reset; Head(54); NameTable; Make(10000H, d, len);
  NEW(f); ASSERT(OT.Open(f, d, len, e)); ASSERT(OT.ReadName(f, e));
  ok := OT.PostScriptName(f, s);
  IF f.bad THEN Out.String("FAIL - a read outside the file"); Out.Ln; failed := TRUE END;
  RETURN ok
END PsName;

PROCEDURE TestPostScriptName;
  VAR f: OT.Font; e: OT.Error; s: ARRAY 80 OF CHAR; short: ARRAY 4 OF CHAR;
    long: ARRAY 65 OF CHAR; i: LONGINT;
BEGIN
  Out.String("# PostScript names"); Out.Ln;
  Built(30000H, 2, 96, 0, f);
  Check(~OT.PostScriptName(f, s) & (s = ""), "none before ReadName");
  ASSERT(OT.ReadName(f, e));
  Check(OT.PostScriptName(f, s), "the built font's"); StrEq(s, "Test", "its name");
  NameBegin; NR(1, 0, 6, 0, -1, "Bad Name"); NR(3, 1, 6, 0, -1, "Good-Name");
  Check(PsName(s), "a blank, then a good one"); StrEq(s, "Good-Name", "the good one");
  NameBegin; NR(1, 1, 6, 0, -1, "Japanese"); NR(3, 1, 4, 0, -1, "Full"); NR(0, 3, 6, 0, -1, "Uni");
  Check(PsName(s), "Mac encoding 1 and name ID 4 passed over"); StrEq(s, "Uni", "platform 0's");
  NameBegin; NR(3, 1, 6, 1, -1, "Wide"); NR(1, 0, 6, 0, -1, "Narrow");
  Check(PsName(s), "a character past 255, then a good one"); StrEq(s, "Narrow", "the good one");
  NameBegin; NR(3, 1, 6, 0, 7, "Odd");
  Check(~PsName(s) & (s = ""), "UTF-16 of an odd length: none");
  NameBegin; NR(1, 0, 6, 0, -1, "");
  Check(~PsName(s) & (s = ""), "empty: none");
  NameBegin; NR(1, 0, 6, 0, 2000, "Far");
  Check(~PsName(s) & (s = ""), "a string past the file: none, unread");
  NameBegin;
  NR(1, 0, 6, 0, -1, "a[b"); NR(1, 0, 6, 0, -1, "a]b"); NR(1, 0, 6, 0, -1, "a(b");
  NR(1, 0, 6, 0, -1, "a)b"); NR(1, 0, 6, 0, -1, "a{b"); NR(1, 0, 6, 0, -1, "a}b");
  NR(1, 0, 6, 0, -1, "a<b"); NR(1, 0, 6, 0, -1, "a>b");
  Check(~PsName(s) & (s = ""), "[ ] ( ) { } < >: none");
  NameBegin; NR(1, 0, 6, 0, -1, "a/b"); NR(1, 0, 6, 0, -1, "a%b"); NR(1, 0, 6, 0, -1, "~!");
  Check(PsName(s), "/ and %, then ~!"); StrEq(s, "~!", "~!");
  FOR i := 0 TO 63 DO long[i] := CHR(ORD("a") + i MOD 26) END; long[64] := 0X;
  NameBegin; NR(1, 0, 6, 0, -1, long);
  Check(~PsName(s) & (s = ""), "64 characters: none");
  long[63] := 0X;
  NameBegin; NR(1, 0, 6, 0, -1, long);
  Check(PsName(s) & (s = long), "63 characters");
  Built(30000H, 2, 96, 0, f); ASSERT(OT.ReadName(f, e));
  Check(~OT.PostScriptName(f, short) & (short = ""), "Test, in 4: none");
  Check(~f.bad, "not bad")
END TestPostScriptName;

(* A bare CFF table of three glyphs, named name (its first byte 0 if
   deleted), in d[0 .. len-1]. If cid, it is CID-keyed, and charset
   format 0 gives glyphs 1 and 2 the CIDs 300 and 1234; if not, the
   SIDs 34 and 66, "A" and "a" (5176, Appendix A). *)
PROCEDURE BuildCff(cid, deleted: BOOLEAN; name: ARRAY OF CHAR; VAR d: OT.Bytes; VAR len: LONGINT);
  VAR n, i, dl, top, cs, cset, fdSel, fdArr, k: LONGINT;
BEGIN
  n := 0; WHILE name[n] # 0X DO INC(n) END;
  IF cid THEN dl := 5 + 6 + 6 + 7 + 7 ELSE dl := 6 + 6 END;
  Begin;
  B(1); B(0); B(4); B(1);                       (* header *)
  W(1); B(1); B(1); B(1 + n);                   (* Name INDEX *)
  FOR i := 0 TO n - 1 DO
    IF (i = 0) & deleted THEN B(0) ELSE B(ORD(name[i])) END
  END;
  W(1); B(1); B(1); B(1 + dl);                  (* Top DICT INDEX *)
  top := tn;
  IF cid THEN B(139); B(139); B(139); B(12); B(30) END;   (* ROS 0 0 0 *)
  B(29); L(0); B(17);                           (* CharStrings *)
  B(29); L(0); B(15);                           (* charset *)
  IF cid THEN
    B(29); L(0); B(12); B(36);                  (* FDArray *)
    B(29); L(0); B(12); B(37)                   (* FDSelect *)
  END;
  ASSERT(tn - top = dl);
  W(0); W(0);                                   (* String and Global Subr INDEXes *)
  cs := tn; W(3); B(1); B(1); B(2); B(3); B(4); B(14); B(14); B(14);
  cset := tn; B(0);
  IF cid THEN W(300); W(1234) ELSE W(34); W(66) END;
  IF cid THEN k := 5 ELSE k := 0 END;           (* past ROS *)
  PL(top + k + 1, cs); PL(top + k + 7, cset);
  IF cid THEN
    fdArr := tn; W(1); B(1); B(1); B(1);        (* one empty font DICT *)
    fdSel := tn; B(0); B(0); B(0); B(0);
    PL(top + 18, fdArr); PL(top + 25, fdSel)
  END;
  len := tn; NEW(d, len + 1);
  FOR i := 0 TO len - 1 DO d[i] := t[i] END
END BuildCff;

PROCEDURE TestCffNames;
  VAR d: OT.Bytes; len: LONGINT; c: Cff.Cff; why: ARRAY 128 OF CHAR;
    s: ARRAY 64 OF CHAR; short: ARRAY 5 OF CHAR;
BEGIN
  Out.String("# CFF names and CIDs"); Out.Ln;
  BuildCff(TRUE, FALSE, "TestCID-Regular", d, len);
  Check(Cff.Open(d, 0, len, c, why) & c.cid, "a CID-keyed CFF opened");
  Eq(c.numGlyphs, 3, "its glyphs");
  Cff.FontName(c, s); StrEq(s, "TestCID-Regular", "FontName");
  Cff.FontName(c, short); StrEq(short, "Test", "FontName cut to fit");
  Eq(Cff.Cid(c, 0), 0, "CID of glyph 0"); Eq(Cff.Cid(c, 1), 300, "CID of glyph 1");
  Eq(Cff.Cid(c, 2), 1234, "CID of glyph 2");
  Eq(Cff.Cid(c, 3), -1, "glyph 3, past the end"); Eq(Cff.Cid(c, -1), -1, "glyph -1");
  Cff.GlyphName(c, 1, s); StrEq(s, "", "no glyph names");
  Check(~c.bad, "not bad");
  BuildCff(FALSE, FALSE, "TestName", d, len);
  Check(Cff.Open(d, 0, len, c, why) & ~c.cid, "a CFF not CID-keyed opened");
  Cff.FontName(c, s); StrEq(s, "TestName", "FontName");
  Eq(Cff.Cid(c, 1), -1, "no CIDs");
  Cff.GlyphName(c, 1, s); StrEq(s, "A", "glyph 1's name");
  Cff.GlyphName(c, 2, s); StrEq(s, "a", "glyph 2's name");
  Check(~c.bad, "not bad");
  BuildCff(FALSE, TRUE, "XDeleted", d, len);
  Check(Cff.Open(d, 0, len, c, why), "a deleted font opened");
  Cff.FontName(c, s); StrEq(s, "", "its FontName, none");
  Check(~c.bad, "not bad")
END TestCffNames;

BEGIN
  failed := FALSE;
  TestFont("../../test/fonts/PoloutTestSans.ttf");
  TestFont("../../test/fonts/PoloutTestSansK.ttf");
  TestFont("../../test/fonts/PoloutTestSerif.otf");
  TestFont("../../test/fonts/PoloutTestSerifX.otf");
  TestReaders;
  TestFailures;
  TestTables;
  TestGsub;
  TestGpos;
  TestPostScriptName;
  TestCffNames;
  IF failed THEN Out.String("FAIL - OpenTypeTest"); Out.Ln END
END OpenTypeTest.
