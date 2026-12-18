MODULE OpenTypePS;
(* OpenTypePS: a subset of an OpenType or TrueType font (OpenTypeSubset)
   as a PostScript font resource, for the PostScript back end to embed
   (PLAN.md, Phase 14.3.7, decision 25): a TrueType font as a Type 42
   font, a CFF one as a FontType 2 font, of LanguageLevel 3, and a
   CID-keyed CFF one as a FontType 3 font over the CIDFont it is.

   Each is defined under the name it is given, with a base encoding
   and each glyph under each name it is shown by, so that a program
   may recode it as it recodes any font.

   A Type 42 font's dictionary is written out, its CharStrings mapping
   each name to its glyph id and its sfnts the subset's bytes in hex
   strings. Each string ends at a table's end or, in glyf, at a
   glyph's, as the specification asks, and has one byte more, a 0, as
   fontforge writes them, which interpreters that once read one byte
   too many need; a table other than glyf longer than a string can be
   (loca and hmtx of a font of some 16000 glyphs) is cut where it
   must be.

   A CFF font is given to the FontSet resource's StartData, through
   an ASCII85 filter, so that the PostScript stays text: the filter's
   text holds "/Name length StartData" and the CFF's bytes, read from
   the filter as from the file. Its glyphs are named as the subset
   names them (OpenTypeCff.Subset's names), but where a seac's
   component keeps its standard name or two names show one glyph: the
   font is then copied with each other name added to its
   CharStrings, and defined again, with its base encoding. A
   CID-keyed font's glyphs have no names, and PostScript shows by
   names, so CidType3 defines it as a CIDFont, and a FontType 3 font
   over it whose BuildGlyph shows each name's CID.

   Like OpenType, it is given the font's bytes, does no input or
   output and imports nothing of Lout's (decision 27).

   Sources: Adobe's "The Type 42 Font Format Specification" (Technical
   Note 5012, 1998); the PostScript Language Reference, third edition,
   sections 5.8.1 (FontSet resources, StartData), 5.7 (FontType 3),
   5.11 (CIDFonts, and glyphshow of a CID) and 3.13.3 (ASCII85); Adobe's "Document Structuring Conventions Specification",
   version 3.0.

   Written for polout (its PLAN.md, Phase 14.3), and moved here, to be
   shared with poroff (polout's decision 45, poroff's decision 12):
   BSD 3-Clause (LICENSE). *)

IMPORT OT := OpenType, Cff := OpenTypeCff;

CONST
  maxString = 65532;  (* an sfnts string's bytes, its 0 not counted *)
  hexLine = 36;       (* bytes in a line of hex *)
  a85Line = 75;       (* characters in a line of ASCII85 *)

TYPE
  (* a glyph shown by a name *)
  Glyph* = RECORD
    name*: Cff.Name;
    gid*: LONGINT
  END;
  Glyphs* = POINTER TO ARRAY OF Glyph;

  (* the base encoding: each code's name, .notdef if NIL *)
  Encoding* = ARRAY 256 OF Cff.Name;

  Buf = RECORD b: OT.Bytes; n: LONGINT END;

(* Writing *)

PROCEDURE Put(VAR w: Buf; c: CHAR);
  VAR b: OT.Bytes; i: LONGINT;
BEGIN
  IF w.n = LEN(w.b^) THEN
    NEW(b, 2 * LEN(w.b^));
    FOR i := 0 TO w.n - 1 DO b[i] := w.b[i] END;
    w.b := b
  END;
  w.b[w.n] := c; INC(w.n)
END Put;

PROCEDURE S(VAR w: Buf; s: ARRAY OF CHAR);
  VAR i: LONGINT;
BEGIN
  i := 0; WHILE (i < LEN(s)) & (s[i] # 0X) DO Put(w, s[i]); INC(i) END
END S;

(* s and a newline *)
PROCEDURE L(VAR w: Buf; s: ARRAY OF CHAR);
BEGIN S(w, s); Put(w, 0AX)
END L;

PROCEDURE Int(VAR w: Buf; v: LONGINT);
  VAR d: ARRAY 24 OF CHAR; i: INTEGER;
BEGIN
  IF v < 0 THEN Put(w, "-"); v := -v END;
  i := 0;
  REPEAT d[i] := CHR(ORD("0") + v MOD 10); v := v DIV 10; INC(i) UNTIL v = 0;
  REPEAT DEC(i); Put(w, d[i]) UNTIL i = 0
END Int;

(* p / q to six places, rounded, without trailing zeros *)
PROCEDURE Ratio(VAR w: Buf; p, q: LONGINT);
  VAR v, f, i: LONGINT;
BEGIN
  IF p < 0 THEN Put(w, "-"); p := -p END;
  v := (p * 1000000 + q DIV 2) DIV q;
  Int(w, v DIV 1000000);
  f := v MOD 1000000;
  IF f # 0 THEN
    Put(w, ".");
    i := 100000;
    WHILE f # 0 DO Put(w, CHR(ORD("0") + f DIV i)); f := f MOD i; i := i DIV 10 END
  END
END Ratio;

PROCEDURE Name(VAR w: Buf; n: Cff.Name);
BEGIN Put(w, "/"); S(w, n^)
END Name;

PROCEDURE Hex(VAR w: Buf; v: LONGINT);
  CONST digits = "0123456789ABCDEF";
  VAR d: ARRAY 17 OF CHAR;
BEGIN
  d := digits; Put(w, d[v DIV 16]); Put(w, d[v MOD 16])
END Hex;

(* The base encoding, as a dictionary's /Encoding *)
PROCEDURE WriteEncoding(VAR w: Buf; VAR enc: Encoding);
  VAR c: LONGINT;
BEGIN
  L(w, "/Encoding 256 array");
  L(w, "0 1 255 { 1 index exch /.notdef put } for");
  FOR c := 0 TO 255 DO
    IF enc[c] # NIL THEN S(w, "dup "); Int(w, c); Put(w, " "); Name(w, enc[c]); L(w, " put") END
  END;
  L(w, "readonly def")
END WriteEncoding;

(* Type 42 *)

PROCEDURE U16(d: OT.Bytes; i: LONGINT): LONGINT;
BEGIN RETURN ORD(d[i]) * 100H + ORD(d[i + 1])
END U16;

PROCEDURE U32(d: OT.Bytes; i: LONGINT): LONGINT;
BEGIN RETURN U16(d, i) * 10000H + U16(d, i + 2)
END U32;

(* The places, in d[0 .. len-1], a TrueType font, where an sfnts string
   may end: each table's start and, in glyf, each glyph's; FALSE if
   the directory does not fit the font *)
PROCEDURE Breaks(d: OT.Bytes; len: LONGINT; VAR br: Cff.Used): BOOLEAN;
  VAR n, i, r, off, tl, glyf, glyfLen, loca, head, g, ng, o: LONGINT;
    long: BOOLEAN;
BEGIN
  NEW(br, len + 1);
  FOR i := 0 TO len DO br[i] := FALSE END;
  br[len] := TRUE;
  IF len < 12 THEN RETURN FALSE END;
  n := U16(d, 4);
  IF 12 + 16 * n > len THEN RETURN FALSE END;
  glyf := -1; loca := -1; head := -1; glyfLen := 0; ng := 0;
  FOR i := 0 TO n - 1 DO
    r := 12 + 16 * i;
    off := U32(d, r + 8); tl := U32(d, r + 12);
    IF (off < 0) OR (tl < 0) OR (off > len) OR (tl > len - off) THEN RETURN FALSE END;
    br[off] := TRUE;
    IF (d[r] = "g") & (d[r + 1] = "l") & (d[r + 2] = "y") & (d[r + 3] = "f") THEN
      glyf := off; glyfLen := tl
    ELSIF (d[r] = "l") & (d[r + 1] = "o") & (d[r + 2] = "c") & (d[r + 3] = "a") THEN
      loca := off; ng := tl
    ELSIF (d[r] = "h") & (d[r + 1] = "e") & (d[r + 2] = "a") & (d[r + 3] = "d") THEN
      IF tl < 54 THEN RETURN FALSE END;
      head := off
    END
  END;
  IF (glyf >= 0) & (loca >= 0) & (head >= 0) THEN
    long := U16(d, head + 50) # 0;
    IF long THEN ng := ng DIV 4 ELSE ng := ng DIV 2 END;
    FOR g := 0 TO ng - 1 DO
      IF long THEN o := U32(d, loca + 4 * g) ELSE o := 2 * U16(d, loca + 2 * g) END;
      IF (o >= 0) & (o <= glyfLen) THEN br[glyf + o] := TRUE END
    END
  END;
  RETURN TRUE
END Breaks;

(* The subset d[0 .. len-1] of the TrueType font f, as a Type 42 font
   named name, in out[0 .. outLen-1]; glyphs[0 .. n-1] are the names
   it is shown by. FALSE, with why, if the subset is damaged. *)
PROCEDURE Type42*(f: OT.Font; d: OT.Bytes; len: LONGINT; name: ARRAY OF CHAR;
                  VAR enc: Encoding; glyphs: Glyphs; n: LONGINT;
                  VAR out: OT.Bytes; VAR outLen: LONGINT;
                  VAR why: ARRAY OF CHAR): BOOLEAN;
  VAR w: Buf; br: Cff.Used; i, p, e, k: LONGINT;
BEGIN
  IF ~Breaks(d, len, br) THEN COPY("a TrueType subset's tables do not fit it", why); RETURN FALSE END;
  NEW(w.b, 2 * len + 4096); w.n := 0;
  S(w, "%%BeginResource: font "); L(w, name);
  L(w, "11 dict begin");
  S(w, "/FontName /"); S(w, name); L(w, " def");
  L(w, "/FontType 42 def");
  L(w, "/FontMatrix [1 0 0 1 0 0] def");
  S(w, "/FontBBox [");
  Ratio(w, f.xMin, f.unitsPerEm); Put(w, " "); Ratio(w, f.yMin, f.unitsPerEm); Put(w, " ");
  Ratio(w, f.xMax, f.unitsPerEm); Put(w, " "); Ratio(w, f.yMax, f.unitsPerEm);
  L(w, "] readonly def");
  L(w, "/PaintType 0 def");
  WriteEncoding(w, enc);
  S(w, "/CharStrings "); Int(w, n + 1); L(w, " dict dup begin");
  L(w, "/.notdef 0 def");
  FOR i := 0 TO n - 1 DO
    IF glyphs[i].name^ # ".notdef" THEN
      Name(w, glyphs[i].name); Put(w, " "); Int(w, glyphs[i].gid); L(w, " def")
    END
  END;
  L(w, "end readonly def");
  L(w, "/sfnts [");
  p := 0;
  WHILE p < len DO
    e := p + maxString;
    IF e >= len THEN e := len
    ELSE
      WHILE (e > p) & ~br[e] DO DEC(e) END;
      IF e = p THEN e := p + maxString END  (* no table's end: cut it *)
    END;
    Put(w, "<"); k := 0;
    WHILE p < e DO
      IF k = hexLine THEN Put(w, 0AX); k := 0 END;
      Hex(w, ORD(d[p])); INC(p); INC(k)
    END;
    L(w, "00>")
  END;
  L(w, "] def");
  L(w, "FontName currentdict end definefont pop");
  L(w, "%%EndResource");
  out := w.b; outLen := w.n;
  RETURN TRUE
END Type42;

(* FontType 2 *)

(* d[s .. e-1] in ASCII85, ended by ~>, in lines no line of which
   begins with %, which a reader of the comments would take for one *)
PROCEDURE A85(VAR w: Buf; d: OT.Bytes; s, e: LONGINT);
  VAR k, i, m, v: LONGINT; c: ARRAY 5 OF CHAR;

  PROCEDURE Char(ch: CHAR);
  BEGIN
    IF k = a85Line THEN Put(w, 0AX); k := 0 END;
    IF (k = 0) & (ch = "%") THEN Put(w, " "); INC(k) END;
    Put(w, ch); INC(k)
  END Char;

BEGIN
  k := 0;
  WHILE s < e DO
    m := e - s; IF m > 4 THEN m := 4 END;
    v := 0;
    FOR i := 0 TO 3 DO
      v := v * 256; IF i < m THEN INC(v, ORD(d[s + i])) END
    END;
    INC(s, m);
    IF (v = 0) & (m = 4) THEN Char("z")
    ELSE
      FOR i := 4 TO 0 BY -1 DO c[i] := CHR(ORD("!") + v MOD 85); v := v DIV 85 END;
      FOR i := 0 TO m DO Char(c[i]) END
    END
  END;
  Char("~"); Char(">"); Put(w, 0AX)
END A85;

(* The subset d[0 .. len-1], a CFF table named name, as a FontType 2
   font, in out[0 .. outLen-1]; glyphs[0 .. n-1] are the names it is
   shown by. FALSE, with why, if the subset is damaged or CID-keyed. *)
PROCEDURE Type2*(d: OT.Bytes; len: LONGINT; name: ARRAY OF CHAR;
                 VAR enc: Encoding; glyphs: Glyphs; n: LONGINT;
                 VAR out: OT.Bytes; VAR outLen: LONGINT;
                 VAR why: ARRAY OF CHAR): BOOLEAN;
  VAR w, h: Buf; c: Cff.Cff; i, more: LONGINT; own: ARRAY 256 OF CHAR;
    gn: Cff.Names;
BEGIN
  IF ~Cff.Open(d, 0, len, c, why) THEN RETURN FALSE END;
  IF c.cid THEN COPY("a CID-keyed CFF font", why); RETURN FALSE END;

  (* the name each glyph is shown by that is not its own *)
  NEW(gn, n); more := 0;
  FOR i := 0 TO n - 1 DO
    gn[i] := NIL;
    IF (glyphs[i].gid >= 0) & (glyphs[i].gid < c.numGlyphs) THEN
      Cff.GlyphName(c, glyphs[i].gid, own);
      IF own # glyphs[i].name^ THEN
        NEW(gn[i], LEN(own) + 1); COPY(own, gn[i]^); INC(more)
      END
    END
  END;

  (* what the filter gives *)
  NEW(h.b, len + 256); h.n := 0;
  Put(h, "/"); S(h, name); Put(h, " "); Int(h, len); S(h, " StartData ");
  FOR i := 0 TO len - 1 DO Put(h, d[i]) END;

  NEW(w.b, len * 5 DIV 4 + len DIV 50 + 4096 + 40 * n); w.n := 0;
  S(w, "%%BeginResource: font "); L(w, name);
  L(w, "/FontSetInit /ProcSet findresource begin");
  L(w, "currentfile /ASCII85Decode filter cvx exec");
  A85(w, h.b, 0, h.n);
  (* no end: StartData ends FontSetInit's dictionary itself *)
  Put(w, "/"); S(w, name); L(w, " findfont dup length dict begin");
  L(w, "{ 1 index /FID ne { def } { pop pop } ifelse } forall");
  WriteEncoding(w, enc);
  IF more > 0 THEN
    S(w, "/CharStrings CharStrings dup length "); Int(w, more); L(w, " add dict copy def");
    FOR i := 0 TO n - 1 DO
      IF gn[i] # NIL THEN
        S(w, "CharStrings "); Name(w, glyphs[i].name); S(w, " CharStrings ");
        Name(w, gn[i]); L(w, " get put")
      END
    END
  END;
  Put(w, "/"); S(w, name); L(w, " currentdict end definefont pop");
  L(w, "%%EndResource");
  out := w.b; outLen := w.n;
  RETURN TRUE
END Type2;

(* A CID-keyed font *)

(* The subset d[0 .. len-1] of the CID-keyed CFF font f, as a FontType 3
   font named name over the CIDFont the subset defines, in
   out[0 .. outLen-1]; glyphs[0 .. n-1] are the names it is shown by.
   FALSE, with why, if the subset is damaged or not CID-keyed.

   A CIDFont is shown by CID, and a program shows by names, through an
   encoding it may change. So the CIDFont, given to StartData as Type2
   gives a font, is defined under the subset's own name (FontName), and
   a FontType 3 font under name maps each name to its glyph's CID and
   width: its BuildGlyph sets the width, from hmtx, as Type 42's and
   FontType 2's fonts are set by, and shows the CID by glyphshow. Its
   glyph space is the font's units; the CIDFont is scaled to them. *)
PROCEDURE CidType3*(f: OT.Font; d: OT.Bytes; len: LONGINT;
                    name: ARRAY OF CHAR; VAR enc: Encoding; glyphs: Glyphs;
                    n: LONGINT; VAR out: OT.Bytes; VAR outLen: LONGINT;
                    VAR why: ARRAY OF CHAR): BOOLEAN;
  VAR w, h: Buf; c: Cff.Cff; i, g: LONGINT; cidName: ARRAY 256 OF CHAR;

  PROCEDURE Glyph(nm: ARRAY OF CHAR; g: LONGINT);
  BEGIN
    Put(w, "/"); S(w, nm); S(w, " ["); Int(w, Cff.Cid(c, g)); Put(w, " ");
    Int(w, OT.Advance(f, g)); L(w, "] def")
  END Glyph;

BEGIN
  IF ~Cff.Open(d, 0, len, c, why) THEN RETURN FALSE END;
  IF ~c.cid THEN COPY("a CFF font not CID-keyed", why); RETURN FALSE END;
  IF f.unitsPerEm <= 0 THEN COPY("a font of no units to the em", why); RETURN FALSE END;
  Cff.FontName(c, cidName);
  IF cidName = "" THEN COPY("a CFF font with no name", why); RETURN FALSE END;
  FOR i := 0 TO n - 1 DO
    g := glyphs[i].gid;
    IF (g < 0) OR (g >= c.numGlyphs) OR (Cff.Cid(c, g) < 0) THEN
      COPY("a glyph not in the subset", why); RETURN FALSE
    END
  END;

  NEW(h.b, len + 256); h.n := 0;
  Put(h, "/"); S(h, cidName); Put(h, " "); Int(h, len); S(h, " StartData ");
  FOR i := 0 TO len - 1 DO Put(h, d[i]) END;

  NEW(w.b, len * 5 DIV 4 + len DIV 50 + 4096 + 60 * n); w.n := 0;
  S(w, "%%BeginResource: font "); L(w, name);
  L(w, "/FontSetInit /ProcSet findresource begin");
  L(w, "currentfile /ASCII85Decode filter cvx exec");
  A85(w, h.b, 0, h.n);
  L(w, "12 dict begin");
  S(w, "/FontName /"); S(w, name); L(w, " def");
  L(w, "/FontType 3 def");
  S(w, "/FontMatrix ["); Ratio(w, 1, f.unitsPerEm); S(w, " 0 0 ");
  Ratio(w, 1, f.unitsPerEm); L(w, " 0 0] def");
  S(w, "/FontBBox ["); Int(w, f.xMin); Put(w, " "); Int(w, f.yMin); Put(w, " ");
  Int(w, f.xMax); Put(w, " "); Int(w, f.yMax); L(w, "] readonly def");
  L(w, "/PaintType 0 def");
  WriteEncoding(w, enc);
  S(w, "/CIDFont /"); S(w, cidName); S(w, " /CIDFont findresource ");
  Int(w, f.unitsPerEm); L(w, " scalefont def");
  (* each name's CID and width *)
  S(w, "/Glyphs "); Int(w, n + 1); L(w, " dict dup begin");
  Glyph(".notdef", 0);
  FOR i := 0 TO n - 1 DO
    IF glyphs[i].name^ # ".notdef" THEN Glyph(glyphs[i].name^, glyphs[i].gid) END
  END;
  L(w, "end readonly def");
  L(w, "/BuildGlyph { exch begin Glyphs exch 2 copy known not { pop /.notdef } if");
  L(w, "  get aload pop 0 FontBBox aload pop setcachedevice");
  L(w, "  CIDFont setfont 0 0 moveto glyphshow end } bind def");
  L(w, "/BuildChar { 1 index /Encoding get exch get");
  L(w, "  1 index /BuildGlyph get exec } bind def");
  L(w, "FontName currentdict end definefont pop");
  L(w, "%%EndResource");
  out := w.b; outLen := w.n;
  RETURN TRUE
END CidType3;

END OpenTypePS.
