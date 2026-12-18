MODULE OpenType;
(* OpenType: an OpenType or TrueType font file's table directory and
   its tables, read for a program that applies its own rules to them
   (decision 2): head, maxp, hhea, hmtx, OS/2, post (formats 1, 2, 2.5
   and 3), name (and its PostScript name, checked), cmap (formats 4
   and 12), loca and glyf, CFF (through OpenTypeCff), kern, and GSUB
   and GPOS, walked as scripts, language systems, features, lookups
   and their subtables, with coverage and class definitions, value
   records, single substitutions, ligatures and pair adjustments.

   It is given the file's bytes and does no input or output. Open reads
   only the table directory, and each table is read when the caller
   asks, so that a caller decides which it needs and in which order it
   finds what is wrong. Values are in the font's units (unitsPerEm to
   the em). Offsets given and taken are from the start of the file.

   A bad font is never a halt: every read is checked against the
   file's length, and one outside it reads 0, sets bad, and records
   where in badAt. A failure is given as a kind with a detail (decision
   3): a table's tag, a directory entry's index, an offset, so that each
   program gives its own diagnostic. Nothing beyond the file's bounds
   is checked: a table shorter than its fields, or an offset that leads
   into another table, is read as it is, and its caller judges it, with
   the lengths given.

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

  (* failure kinds: what Error.kind says *)
  ok* = 0;
  noOffsetTable* = 1;   (* fewer than 12 bytes *)
  unknownType* = 2;     (* tag: the first four bytes *)
  collection* = 3;      (* a font collection, ttcf *)
  shortDirectory* = 4;  (* index: the directory entry cut short *)
  tableOutside* = 5;    (* tag, index: a table that ends past the file *)
  noTable* = 6;         (* tag: a table the font does not have *)
  pastEnd* = 7;         (* tag, offset: a read past the file's end *)
  badCff* = 8;          (* text: OpenTypeCff's reason *)

  (* value record fields, as ValueFormat's bits *)
  xPlacement* = 1; yPlacement* = 2; xAdvance* = 4; yAdvance* = 8;

TYPE
  Bytes* = Cff.Bytes;
  Ints* = POINTER TO ARRAY OF LONGINT;
  Tags = POINTER TO ARRAY OF ARRAY 5 OF CHAR;

  Error* = RECORD
    kind*: INTEGER;
    tag*: ARRAY 5 OF CHAR;   (* "" if none *)
    index*, offset*: LONGINT;
    text*: ARRAY 128 OF CHAR
  END;

  Font* = POINTER TO FontDesc;
  FontDesc* = RECORD
    data-: Bytes; len-: LONGINT;
    bad-: BOOLEAN;                  (* a read fell outside the file *)
    badAt-: LONGINT;                (* the first, where it began *)
    outlines-: INTEGER;             (* trueType or cff *)
    nTables-: LONGINT;
    tags: Tags; offs, sizes: Ints;
    (* head, by ReadHead *)
    headVersion-, unitsPerEm-: LONGINT;
    xMin-, yMin-, xMax-, yMax-: LONGINT;
    indexToLocFormat-: LONGINT;
    (* maxp, by ReadMaxp *)
    numGlyphs-: LONGINT;
    (* hhea, by ReadHhea *)
    ascender-, descender-, lineGap-, numHMetrics-: LONGINT;
    hmtx: LONGINT;                  (* by ReadHmtx, or -1 *)
    (* OS/2, by ReadOS2: each field 0 if the table is too short to
       have it, xHeight and capHeight also if its version is below 2 *)
    os2Len-, os2Version-, weightClass-, fsType-: LONGINT;
    typoAscender-, typoDescender-: LONGINT;
    xHeight-, capHeight-: LONGINT;
    (* post, by ReadPost: each field 0 if the table is too short *)
    postLen-, postFormat-: LONGINT; (* the format 10000H times its version *)
    italicAngle-: REAL;
    underlinePosition-, underlineThickness-: LONGINT;
    isFixedPitch-, minMemType42-, maxMemType42-: LONGINT;
    postGlyphs-: LONGINT;           (* format 2's and 2.5's numberOfGlyphs *)
    postOff, nPostStrs-: LONGINT;
    postStrs: Ints;                 (* format 2's names, at their lengths *)
    postCut-: BOOLEAN;              (* format 2's last name is cut short *)
    (* name, by ReadName *)
    nameOff, nameVersion-, nameCount-: LONGINT;
    (* cmap, by ReadCmap *)
    cmapOff, cmapLen-, cmapVersion-, cmapCount-: LONGINT;
    (* loca and glyf, by ReadGlyf *)
    loca, glyf, glyfLen: LONGINT;
    (* CFF, by ReadCff *)
    cffOff-, cffLen-: LONGINT;
    cffFont-: Cff.Cff;
    (* kern, by ReadKern *)
    kernOff, kernLen-, kernVersion-, kernTables-: LONGINT
  END;

VAR
  mac: ARRAY 258 OF ARRAY 18 OF CHAR;  (* the Macintosh glyph names *)
  macN: LONGINT;

(* Reading, checked *)

(* Records a read outside the file, at i *)
PROCEDURE MarkBad*(f: Font; i: LONGINT);
BEGIN
  IF ~f.bad THEN f.bad := TRUE; f.badAt := i END
END MarkBad;

PROCEDURE U8*(f: Font; i: LONGINT): LONGINT;
BEGIN
  IF (i < 0) OR (i >= f.len) THEN MarkBad(f, i); RETURN 0 END;
  RETURN ORD(f.data[i])
END U8;

PROCEDURE S8*(f: Font; i: LONGINT): LONGINT;
  VAR v: LONGINT;
BEGIN
  v := U8(f, i);
  IF v >= 128 THEN DEC(v, 256) END;
  RETURN v
END S8;

PROCEDURE U16*(f: Font; i: LONGINT): LONGINT;
BEGIN
  IF (i < 0) OR (i + 2 > f.len) THEN MarkBad(f, i); RETURN 0 END;
  RETURN ORD(f.data[i]) * 256 + ORD(f.data[i + 1])
END U16;

PROCEDURE S16*(f: Font; i: LONGINT): LONGINT;
  VAR v: LONGINT;
BEGIN
  v := U16(f, i);
  IF v >= 32768 THEN DEC(v, 65536) END;
  RETURN v
END S16;

PROCEDURE U32*(f: Font; i: LONGINT): LONGINT;
BEGIN
  IF (i < 0) OR (i + 4 > f.len) THEN MarkBad(f, i); RETURN 0 END;
  RETURN U16(f, i) * 65536 + U16(f, i + 2)
END U32;

PROCEDURE S32*(f: Font; i: LONGINT): LONGINT;
  VAR v: LONGINT;
BEGIN
  v := U32(f, i);
  IF v >= 80000000H THEN DEC(v, 100000000H) END;
  RETURN v
END S32;

(* Whether the four bytes at i are tag t *)
PROCEDURE IsTag*(f: Font; i: LONGINT; t: ARRAY OF CHAR): BOOLEAN;
  VAR k: LONGINT;
BEGIN
  IF (i < 0) OR (i + 4 > f.len) THEN MarkBad(f, i); RETURN FALSE END;
  FOR k := 0 TO 3 DO
    IF f.data[i + k] # t[k] THEN RETURN FALSE END
  END;
  RETURN TRUE
END IsTag;

(* The four bytes at i, as a tag *)
PROCEDURE GetTag*(f: Font; i: LONGINT; VAR t: ARRAY OF CHAR);
  VAR k: LONGINT;
BEGIN
  FOR k := 0 TO 3 DO t[k] := CHR(U8(f, i + k)) END;
  t[4] := 0X
END GetTag;

(* c, twice as long *)
PROCEDURE Grow*(c: Ints): Ints;
  VAR d: Ints; i: LONGINT;
BEGIN
  NEW(d, 2 * LEN(c^) + 1);
  FOR i := 0 TO LEN(c^) - 1 DO d[i] := c[i] END;
  RETURN d
END Grow;

PROCEDURE Fail(VAR e: Error; kind: INTEGER; tag: ARRAY OF CHAR;
               index, offset: LONGINT);
BEGIN
  e.kind := kind; COPY(tag, e.tag); e.index := index; e.offset := offset;
  e.text := ""
END Fail;

(* FALSE, with pastEnd for table t, if a read has fallen outside *)
PROCEDURE Checked(f: Font; t: ARRAY OF CHAR; VAR e: Error): BOOLEAN;
BEGIN
  IF f.bad THEN Fail(e, pastEnd, t, -1, f.badAt); RETURN FALSE END;
  Fail(e, ok, "", -1, -1);
  RETURN TRUE
END Checked;

(* The table directory *)

(* Entry i of the directory: its tag, offset and length *)
PROCEDURE Entry*(f: Font; i: LONGINT; VAR t: ARRAY OF CHAR; VAR o, n: LONGINT);
BEGIN
  COPY(f.tags[i], t); o := f.offs[i]; n := f.sizes[i]
END Entry;

(* The table tagged t: its offset and length, FALSE if there is none;
   the first, if the directory names it twice *)
PROCEDURE Table*(f: Font; t: ARRAY OF CHAR; VAR o, n: LONGINT): BOOLEAN;
  VAR i: LONGINT;
BEGIN
  FOR i := 0 TO f.nTables - 1 DO
    IF f.tags[i] = t THEN o := f.offs[i]; n := f.sizes[i]; RETURN TRUE END
  END;
  o := -1; n := 0; RETURN FALSE
END Table;

(* Whether the font has table t *)
PROCEDURE Has*(f: Font; t: ARRAY OF CHAR): BOOLEAN;
  VAR o, n: LONGINT;
BEGIN RETURN Table(f, t, o, n)
END Has;

(* Opens the font in d[0 .. len-1], given a new f (NEW it, or a record
   that extends FontDesc), reading its offset table and its table
   directory: FALSE, with e, if they cannot be read. The tables are
   read by the Read procedures below. *)
PROCEDURE Open*(f: Font; d: Bytes; len: LONGINT; VAR e: Error): BOOLEAN;
  VAR i, r, o, tn, n, k: LONGINT; t: ARRAY 5 OF CHAR;
BEGIN
  f.data := d; f.len := len; f.bad := FALSE; f.badAt := -1;
  f.nTables := 0; NEW(f.tags, 1); NEW(f.offs, 1); NEW(f.sizes, 1);
  f.headVersion := 0; f.unitsPerEm := 0; f.xMin := 0; f.yMin := 0;
  f.xMax := 0; f.yMax := 0; f.indexToLocFormat := 0; f.numGlyphs := 0;
  f.ascender := 0; f.descender := 0; f.lineGap := 0; f.numHMetrics := 0;
  f.hmtx := -1;
  f.os2Len := 0; f.os2Version := 0; f.weightClass := 0; f.fsType := 0;
  f.typoAscender := 0; f.typoDescender := 0; f.xHeight := 0; f.capHeight := 0;
  f.postLen := 0; f.postFormat := 0; f.italicAngle := 0;
  f.underlinePosition := 0; f.underlineThickness := 0; f.isFixedPitch := 0;
  f.minMemType42 := 0; f.maxMemType42 := 0; f.postGlyphs := 0;
  f.postOff := -1; f.nPostStrs := 0; f.postStrs := NIL; f.postCut := FALSE;
  f.nameOff := -1; f.nameVersion := 0; f.nameCount := 0;
  f.cmapOff := -1; f.cmapLen := 0; f.cmapVersion := 0; f.cmapCount := 0;
  f.loca := -1; f.glyf := -1; f.glyfLen := 0;
  f.cffOff := -1; f.cffLen := 0; f.cffFont := NIL;
  f.kernOff := -1; f.kernLen := 0; f.kernVersion := 0; f.kernTables := 0;
  IF len < 12 THEN Fail(e, noOffsetTable, "", -1, -1); RETURN FALSE END;
  IF IsTag(f, 0, "ttcf") THEN Fail(e, collection, "ttcf", -1, 0); RETURN FALSE
  ELSIF IsTag(f, 0, "OTTO") THEN f.outlines := cff
  ELSIF (U32(f, 0) = 10000H) OR IsTag(f, 0, "true") THEN f.outlines := trueType
  ELSE GetTag(f, 0, t); Fail(e, unknownType, t, -1, 0); RETURN FALSE
  END;
  n := U16(f, 4);
  NEW(f.tags, n + 1); NEW(f.offs, n + 1); NEW(f.sizes, n + 1);
  FOR i := 0 TO n - 1 DO
    r := 12 + 16 * i;
    IF r + 16 > len THEN Fail(e, shortDirectory, "", i, r); RETURN FALSE END;
    FOR k := 0 TO 3 DO f.tags[i][k] := f.data[r + k] END;
    f.tags[i][4] := 0X;
    o := U32(f, r + 8); tn := U32(f, r + 12);
    IF o + tn > len THEN
      Fail(e, tableOutside, f.tags[i], i, o); RETURN FALSE
    END;
    f.offs[i] := o; f.sizes[i] := tn;
    f.nTables := i + 1
  END;
  Fail(e, ok, "", -1, -1);
  RETURN TRUE
END Open;

(* The tables *)

(* head *)
PROCEDURE ReadHead*(f: Font; VAR e: Error): BOOLEAN;
  VAR t, n: LONGINT;
BEGIN
  IF ~Table(f, "head", t, n) THEN Fail(e, noTable, "head", -1, -1); RETURN FALSE END;
  f.headVersion := U32(f, t);
  f.unitsPerEm := U16(f, t + 18);
  f.xMin := S16(f, t + 36); f.yMin := S16(f, t + 38);
  f.xMax := S16(f, t + 40); f.yMax := S16(f, t + 42);
  f.indexToLocFormat := S16(f, t + 50);
  RETURN Checked(f, "head", e)
END ReadHead;

(* maxp *)
PROCEDURE ReadMaxp*(f: Font; VAR e: Error): BOOLEAN;
  VAR t, n: LONGINT;
BEGIN
  IF ~Table(f, "maxp", t, n) THEN Fail(e, noTable, "maxp", -1, -1); RETURN FALSE END;
  f.numGlyphs := U16(f, t + 4);
  RETURN Checked(f, "maxp", e)
END ReadMaxp;

(* hhea *)
PROCEDURE ReadHhea*(f: Font; VAR e: Error): BOOLEAN;
  VAR t, n: LONGINT;
BEGIN
  IF ~Table(f, "hhea", t, n) THEN Fail(e, noTable, "hhea", -1, -1); RETURN FALSE END;
  f.ascender := S16(f, t + 4); f.descender := S16(f, t + 6);
  f.lineGap := S16(f, t + 8); f.numHMetrics := U16(f, t + 34);
  RETURN Checked(f, "hhea", e)
END ReadHhea;

(* hmtx, after ReadMaxp and ReadHhea; its length in n, for the caller to
   judge against numHMetrics and numGlyphs *)
PROCEDURE ReadHmtx*(f: Font; VAR n: LONGINT; VAR e: Error): BOOLEAN;
BEGIN
  IF ~Table(f, "hmtx", f.hmtx, n) THEN
    f.hmtx := -1; Fail(e, noTable, "hmtx", -1, -1); RETURN FALSE
  END;
  Fail(e, ok, "", -1, -1);
  RETURN TRUE
END ReadHmtx;

(* OS/2: each field that the table's length covers; xHeight and
   capHeight, version 2's, only from version 2 *)
PROCEDURE ReadOS2*(f: Font; VAR e: Error): BOOLEAN;
  VAR t, n: LONGINT;
BEGIN
  IF ~Table(f, "OS/2", t, n) THEN Fail(e, noTable, "OS/2", -1, -1); RETURN FALSE END;
  f.os2Len := n;
  IF n >= 2 THEN f.os2Version := U16(f, t) END;
  IF n >= 6 THEN f.weightClass := U16(f, t + 4) END;
  IF n >= 10 THEN f.fsType := U16(f, t + 8) END;
  IF n >= 72 THEN f.typoAscender := S16(f, t + 68); f.typoDescender := S16(f, t + 70) END;
  IF (f.os2Version >= 2) & (n >= 90) THEN
    f.xHeight := S16(f, t + 86); f.capHeight := S16(f, t + 88)
  END;
  RETURN Checked(f, "OS/2", e)
END ReadOS2;

(* post: its header's fields that its length covers, and format 2's
   names, which stop where the table does (postCut if the last is cut
   short) *)
PROCEDURE ReadPost*(f: Font; VAR e: Error): BOOLEAN;
  VAR t, n, q, end: LONGINT;
BEGIN
  IF ~Table(f, "post", t, n) THEN Fail(e, noTable, "post", -1, -1); RETURN FALSE END;
  f.postOff := t; f.postLen := n;
  IF n >= 4 THEN f.postFormat := U32(f, t) END;
  IF n >= 8 THEN f.italicAngle := S32(f, t + 4) / 65536.0 END;
  IF n >= 10 THEN f.underlinePosition := S16(f, t + 8) END;
  IF n >= 12 THEN f.underlineThickness := S16(f, t + 10) END;
  IF n >= 16 THEN f.isFixedPitch := U32(f, t + 12) END;
  IF n >= 20 THEN f.minMemType42 := U32(f, t + 16) END;
  IF n >= 24 THEN f.maxMemType42 := U32(f, t + 20) END;
  IF ((f.postFormat = 20000H) OR (f.postFormat = 25000H)) & (n >= 34) THEN
    f.postGlyphs := U16(f, t + 32)
  END;
  IF (f.postFormat = 20000H) & (n >= 34) THEN
    end := t + n; q := t + 34 + 2 * f.postGlyphs;
    NEW(f.postStrs, 64);
    WHILE (q < end) & ~f.bad & ~f.postCut DO
      IF q + 1 + U8(f, q) > end THEN f.postCut := TRUE
      ELSE
        IF f.nPostStrs = LEN(f.postStrs^) THEN f.postStrs := Grow(f.postStrs) END;
        f.postStrs[f.nPostStrs] := q; INC(f.nPostStrs);
        INC(q, 1 + U8(f, q))
      END
    END
  END;
  RETURN Checked(f, "post", e)
END ReadPost;

(* The name of the Macintosh standard order's glyph i, "" if none *)
PROCEDURE MacName*(i: LONGINT; VAR s: ARRAY OF CHAR);
BEGIN
  IF (i >= 0) & (i < macN) THEN COPY(mac[i], s) ELSE s[0] := 0X END
END MacName;

(* Format 2's name k (its index less 258), "" if none *)
PROCEDURE PostString*(f: Font; k: LONGINT; VAR s: ARRAY OF CHAR);
  VAR q, n, j: LONGINT;
BEGIN
  s[0] := 0X;
  IF (k < 0) OR (k >= f.nPostStrs) THEN RETURN END;
  q := f.postStrs[k]; n := U8(f, q);
  IF n > LEN(s) - 1 THEN n := LEN(s) - 1 END;
  FOR j := 0 TO n - 1 DO s[j] := f.data[q + 1 + j] END;
  s[n] := 0X
END PostString;

(* The index that post gives glyph g, in the Macintosh order (below
   258) or format 2's names (258 on), -1 if none: g itself in format 1,
   its entry in format 2, g and its offset in format 2.5 *)
PROCEDURE PostIndex*(f: Font; g: LONGINT): LONGINT;
BEGIN
  IF g < 0 THEN RETURN -1
  ELSIF f.postFormat = 10000H THEN
    IF g < macN THEN RETURN g END
  ELSIF (f.postFormat = 20000H) & (g < f.postGlyphs) THEN
    RETURN U16(f, f.postOff + 34 + 2 * g)
  ELSIF (f.postFormat = 25000H) & (g < f.postGlyphs) THEN
    RETURN g + S8(f, f.postOff + 34 + g)
  END;
  RETURN -1
END PostIndex;

(* The name that post gives glyph g, "" if none *)
PROCEDURE PostName*(f: Font; g: LONGINT; VAR s: ARRAY OF CHAR);
  VAR x: LONGINT;
BEGIN
  x := PostIndex(f, g);
  IF x < 258 THEN MacName(x, s) ELSE PostString(f, x - 258, s) END
END PostName;

(* name: its records, by NameRecord *)
PROCEDURE ReadName*(f: Font; VAR e: Error): BOOLEAN;
  VAR t, n: LONGINT;
BEGIN
  IF ~Table(f, "name", t, n) THEN Fail(e, noTable, "name", -1, -1); RETURN FALSE END;
  f.nameOff := t; f.nameVersion := U16(f, t); f.nameCount := U16(f, t + 2);
  RETURN Checked(f, "name", e)
END ReadName;

(* name's record i: its platform, encoding, language and name IDs, and
   where its string is, and its length in bytes *)
PROCEDURE NameRecord*(f: Font; i: LONGINT;
                      VAR platform, encoding, language, nameID, o, n: LONGINT);
  VAR r: LONGINT;
BEGIN
  r := f.nameOff + 6 + 12 * i;
  platform := U16(f, r); encoding := U16(f, r + 2); language := U16(f, r + 4);
  nameID := U16(f, r + 6); n := U16(f, r + 8);
  o := f.nameOff + U16(f, f.nameOff + 4) + U16(f, r + 10)
END NameRecord;

(* The font's PostScript name, name ID 6, after ReadName: the first
   record of it, in the table's order, that the specification's rules
   allow ("name", name ID 6): Macintosh Roman (platform 1, encoding 0)
   or UTF-16BE (platforms 0 and 3), of 1 to 63 characters, each
   printable ASCII (33 to 126) and none of [ ] ( ) { } < > / %. FALSE,
   with s "", if none is, or s is too short for it. A record whose
   string lies outside the file is passed over, unread. *)
PROCEDURE PostScriptName*(f: Font; VAR s: ARRAY OF CHAR): BOOLEAN;
  VAR i, k, platform, encoding, language, id, o, n, step, c: LONGINT; ok: BOOLEAN;
BEGIN
  s[0] := 0X;
  IF f.nameOff < 0 THEN RETURN FALSE END;
  FOR i := 0 TO f.nameCount - 1 DO
    NameRecord(f, i, platform, encoding, language, id, o, n);
    IF (id = 6) & ((platform = 1) & (encoding = 0) OR (platform = 0) OR (platform = 3))
        & (o >= 0) & (o + n <= f.len) THEN
      IF platform = 1 THEN step := 1 ELSE step := 2 END;
      ok := (n > 0) & (n MOD step = 0) & (n DIV step <= 63) & (n DIV step < LEN(s));
      k := 0;
      WHILE ok & (k < n DIV step) DO
        c := ORD(f.data[o + k * step + step - 1]);
        IF (step = 2) & (f.data[o + k * step] # 0X) OR (c < 33) OR (c > 126)
            OR (c = ORD("[")) OR (c = ORD("]")) OR (c = ORD("(")) OR (c = ORD(")"))
            OR (c = ORD("{")) OR (c = ORD("}")) OR (c = ORD("<")) OR (c = ORD(">"))
            OR (c = ORD("/")) OR (c = ORD("%")) THEN
          ok := FALSE
        ELSE s[k] := CHR(c); INC(k)
        END
      END;
      IF ok THEN s[k] := 0X; RETURN TRUE END;
      s[0] := 0X
    END
  END;
  RETURN FALSE
END PostScriptName;

(* cmap: its encoding records, by CmapRecord *)
PROCEDURE ReadCmap*(f: Font; VAR e: Error): BOOLEAN;
  VAR t, n: LONGINT;
BEGIN
  IF ~Table(f, "cmap", t, n) THEN Fail(e, noTable, "cmap", -1, -1); RETURN FALSE END;
  f.cmapOff := t; f.cmapLen := n;
  f.cmapVersion := U16(f, t); f.cmapCount := U16(f, t + 2);
  RETURN Checked(f, "cmap", e)
END ReadCmap;

(* cmap's encoding record i: its platform and encoding, and where its
   subtable is *)
PROCEDURE CmapRecord*(f: Font; i: LONGINT; VAR platform, encoding, o: LONGINT);
  VAR r: LONGINT;
BEGIN
  r := f.cmapOff + 4 + 8 * i;
  platform := U16(f, r); encoding := U16(f, r + 2);
  o := f.cmapOff + U32(f, r + 4)
END CmapRecord;

(* The format of the cmap subtable at o *)
PROCEDURE CmapFormat*(f: Font; o: LONGINT): LONGINT;
BEGIN RETURN U16(f, o)
END CmapFormat;

(* Format 4's segments, at o *)
PROCEDURE Cmap4Segments*(f: Font; o: LONGINT): LONGINT;
BEGIN RETURN U16(f, o + 6) DIV 2
END Cmap4Segments;

(* Format 4's segment i, of n, at o: its codes start to end, its
   idDelta and idRangeOffset, and where that idRangeOffset is, from
   which it counts *)
PROCEDURE Cmap4Segment*(f: Font; o, n, i: LONGINT;
                        VAR start, end, delta, range, at: LONGINT);
BEGIN
  end := U16(f, o + 14 + 2 * i);
  start := U16(f, o + 16 + 2 * n + 2 * i);
  delta := U16(f, o + 16 + 4 * n + 2 * i);
  at := o + 16 + 6 * n + 2 * i;
  range := U16(f, at)
END Cmap4Segment;

(* Format 12's groups, at o *)
PROCEDURE Cmap12Groups*(f: Font; o: LONGINT): LONGINT;
BEGIN RETURN U32(f, o + 12)
END Cmap12Groups;

(* Format 12's group i, at o: its codes start to end, and the glyph of
   start *)
PROCEDURE Cmap12Group*(f: Font; o, i: LONGINT; VAR start, end, glyph: LONGINT);
  VAR r: LONGINT;
BEGIN
  r := o + 16 + 12 * i;
  start := U32(f, r); end := U32(f, r + 4); glyph := U32(f, r + 8)
END Cmap12Group;

(* The glyph that the cmap subtable at o, of format 4 or 12, gives
   code u, 0 if none *)
PROCEDURE CmapGlyph*(f: Font; o, u: LONGINT): LONGINT;
  VAR fmt, n, lo, hi, m, s, e, d, ro, at, g: LONGINT;
BEGIN
  fmt := U16(f, o);
  IF u < 0 THEN RETURN 0
  ELSIF fmt = 12 THEN
    n := Cmap12Groups(f, o); lo := 0; hi := n;
    WHILE (lo < hi) & ~f.bad DO
      m := (lo + hi) DIV 2; Cmap12Group(f, o, m, s, e, g);
      IF u < s THEN hi := m
      ELSIF u > e THEN lo := m + 1
      ELSE RETURN g + u - s
      END
    END
  ELSIF (fmt = 4) & (u < 65536) THEN
    n := Cmap4Segments(f, o); m := 0;
    WHILE (m < n) & ~f.bad DO
      Cmap4Segment(f, o, n, m, s, e, d, ro, at);
      IF u <= e THEN
        IF u < s THEN RETURN 0
        ELSIF ro = 0 THEN RETURN (u + d) MOD 65536
        ELSE
          g := U16(f, at + ro + 2 * (u - s));
          IF g # 0 THEN g := (g + d) MOD 65536 END;
          RETURN g
        END
      END;
      INC(m)
    END
  END;
  RETURN 0
END CmapGlyph;

(* loca and glyf, after ReadHead and ReadMaxp; loca's length in n, for
   the caller to judge against numGlyphs *)
PROCEDURE ReadGlyf*(f: Font; VAR n: LONGINT; VAR e: Error): BOOLEAN;
BEGIN
  IF ~Table(f, "loca", f.loca, n) THEN Fail(e, noTable, "loca", -1, -1); RETURN FALSE END;
  IF ~Table(f, "glyf", f.glyf, f.glyfLen) THEN
    Fail(e, noTable, "glyf", -1, -1); RETURN FALSE
  END;
  Fail(e, ok, "", -1, -1);
  RETURN TRUE
END ReadGlyf;

(* CFF, through OpenTypeCff *)
PROCEDURE ReadCff*(f: Font; VAR e: Error): BOOLEAN;
BEGIN
  IF ~Table(f, "CFF ", f.cffOff, f.cffLen) THEN
    Fail(e, noTable, "CFF ", -1, -1); RETURN FALSE
  END;
  IF ~Cff.Open(f.data, f.cffOff, f.cffLen, f.cffFont, e.text) THEN
    e.kind := badCff; e.tag := "CFF "; e.index := -1; e.offset := f.cffOff;
    f.cffFont := NIL;
    RETURN FALSE
  END;
  Fail(e, ok, "", -1, -1);
  RETURN TRUE
END ReadCff;

(* The CFF table, after ReadCff; NIL if there is none *)
PROCEDURE CffOf*(f: Font): Cff.Cff;
BEGIN RETURN f.cffFont
END CffOf;

(* Glyphs *)

(* The advance width of glyph g, after ReadHmtx *)
PROCEDURE Advance*(f: Font; g: LONGINT): LONGINT;
BEGIN
  IF (g < 0) OR (g >= f.numGlyphs) OR (f.hmtx < 0) OR (f.numHMetrics <= 0) THEN
    RETURN 0
  ELSIF g < f.numHMetrics THEN RETURN U16(f, f.hmtx + 4 * g)
  ELSE RETURN U16(f, f.hmtx + 4 * (f.numHMetrics - 1))
  END
END Advance;

(* The left side bearing of glyph g, after ReadHmtx *)
PROCEDURE Lsb*(f: Font; g: LONGINT): LONGINT;
BEGIN
  IF (g < 0) OR (g >= f.numGlyphs) OR (f.hmtx < 0) OR (f.numHMetrics <= 0) THEN
    RETURN 0
  ELSIF g < f.numHMetrics THEN RETURN S16(f, f.hmtx + 4 * g + 2)
  ELSE RETURN S16(f, f.hmtx + 4 * f.numHMetrics + 2 * (g - f.numHMetrics))
  END
END Lsb;

(* Where glyph g's data is in glyf, after ReadGlyf, and its length, 0
   if it is empty *)
PROCEDURE GlyfData*(f: Font; g: LONGINT; VAR o, n: LONGINT);
  VAR a, b: LONGINT;
BEGIN
  o := 0; n := 0;
  IF (f.loca < 0) OR (g < 0) OR (g >= f.numGlyphs) THEN RETURN END;
  IF f.indexToLocFormat = 1 THEN
    a := U32(f, f.loca + 4 * g); b := U32(f, f.loca + 4 * g + 4)
  ELSE a := 2 * U16(f, f.loca + 2 * g); b := 2 * U16(f, f.loca + 2 * g + 2)
  END;
  IF (b > a) & (b <= f.glyfLen) THEN o := f.glyf + a; n := b - a
  ELSIF b # a THEN MarkBad(f, f.glyf + a)
  END
END GlyfData;

(* The box that glyph g's header in glyf gives, FALSE if it is empty *)
PROCEDURE GlyfBox*(f: Font; g: LONGINT; VAR x0, y0, x1, y1: LONGINT): BOOLEAN;
  VAR o, n: LONGINT;
BEGIN
  x0 := 0; y0 := 0; x1 := 0; y1 := 0;
  GlyfData(f, g, o, n);
  IF n < 10 THEN RETURN FALSE END;
  x0 := S16(f, o + 2); y0 := S16(f, o + 4); x1 := S16(f, o + 6); y1 := S16(f, o + 8);
  RETURN TRUE
END GlyfBox;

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

(* Hexadecimal digits s[i .. j-1]'s value, -1 if one is not an upper
   case hexadecimal digit *)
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

(* The kern table: version 0's, Microsoft's, whose subtables are given
   by KernSubtable; Apple's version 1 is read as no subtables *)
PROCEDURE ReadKern*(f: Font; VAR e: Error): BOOLEAN;
  VAR t, n: LONGINT;
BEGIN
  IF ~Table(f, "kern", t, n) THEN Fail(e, noTable, "kern", -1, -1); RETURN FALSE END;
  f.kernOff := t; f.kernLen := n;
  f.kernVersion := U16(f, t);
  IF f.kernVersion = 0 THEN f.kernTables := U16(f, t + 2) ELSE f.kernTables := 0 END;
  RETURN Checked(f, "kern", e)
END ReadKern;

(* Where the kern table's first subtable is, after ReadKern; the next
   is at its offset plus its length *)
PROCEDURE KernFirst*(f: Font): LONGINT;
BEGIN RETURN f.kernOff + 4
END KernFirst;

(* The kern subtable at o: its version, length and coverage (its
   format is coverage DIV 256; bit 0 horizontal, 1 minimum, 2 cross
   stream, 3 override) *)
PROCEDURE KernSubtable*(f: Font; o: LONGINT; VAR version, length, coverage: LONGINT);
BEGIN
  version := U16(f, o); length := U16(f, o + 2); coverage := U16(f, o + 4)
END KernSubtable;

(* Format 0's pairs, in the subtable at o *)
PROCEDURE KernPairs*(f: Font; o: LONGINT): LONGINT;
BEGIN RETURN U16(f, o + 6)
END KernPairs;

(* Format 0's pair i, in the subtable at o *)
PROCEDURE KernPair*(f: Font; o, i: LONGINT; VAR left, right, value: LONGINT);
  VAR r: LONGINT;
BEGIN
  r := o + 14 + 6 * i;
  left := U16(f, r); right := U16(f, r + 2); value := S16(f, r + 4)
END KernPair;

(* Format 0's value for glyphs a and b, in the subtable at o, by binary
   search of its pairs (which the format sorts), and whether it has
   one *)
PROCEDURE KernPairValue*(f: Font; o, a, b: LONGINT; VAR v: LONGINT): BOOLEAN;
  VAR lo, hi, m, l, r, key, x: LONGINT;
BEGIN
  v := 0; key := a * 65536 + b;
  lo := 0; hi := KernPairs(f, o);
  WHILE (lo < hi) & ~f.bad DO
    m := (lo + hi) DIV 2; KernPair(f, o, m, l, r, x);
    IF l * 65536 + r = key THEN v := x; RETURN TRUE
    ELSIF l * 65536 + r < key THEN lo := m + 1
    ELSE hi := m
    END
  END;
  RETURN FALSE
END KernPairValue;

(* GSUB and GPOS *)

(* Layout table tag, GSUB or GPOS: its version (10000H times it) and
   where its script, feature and lookup lists are, each -1 if its
   offset is 0 *)
PROCEDURE Layout*(f: Font; tag: ARRAY OF CHAR; VAR version, scripts, features,
                  lookups: LONGINT; VAR e: Error): BOOLEAN;
  VAR t, n: LONGINT;

  PROCEDURE At(o: LONGINT): LONGINT;
    VAR v: LONGINT;
  BEGIN
    v := U16(f, t + o);
    IF v = 0 THEN RETURN -1 ELSE RETURN t + v END
  END At;

BEGIN
  version := 0; scripts := -1; features := -1; lookups := -1;
  IF ~Table(f, tag, t, n) THEN Fail(e, noTable, tag, -1, -1); RETURN FALSE END;
  version := U32(f, t);
  scripts := At(4); features := At(6); lookups := At(8);
  RETURN Checked(f, tag, e)
END Layout;

(* The script list at sl: its scripts, and script i's tag and where
   its table is *)
PROCEDURE ScriptCount*(f: Font; sl: LONGINT): LONGINT;
BEGIN
  IF sl < 0 THEN RETURN 0 ELSE RETURN U16(f, sl) END
END ScriptCount;

PROCEDURE Script*(f: Font; sl, i: LONGINT; VAR tag: ARRAY OF CHAR; VAR s: LONGINT);
BEGIN
  GetTag(f, sl + 2 + 6 * i, tag); s := sl + U16(f, sl + 6 + 6 * i)
END Script;

(* The script at s: its default language system, -1 if none, and its
   others, language system i's tag and where its table is *)
PROCEDURE DefaultLangSys*(f: Font; s: LONGINT): LONGINT;
  VAR v: LONGINT;
BEGIN
  v := U16(f, s);
  IF v = 0 THEN RETURN -1 ELSE RETURN s + v END
END DefaultLangSys;

PROCEDURE LangSysCount*(f: Font; s: LONGINT): LONGINT;
BEGIN RETURN U16(f, s + 2)
END LangSysCount;

PROCEDURE LangSys*(f: Font; s, i: LONGINT; VAR tag: ARRAY OF CHAR; VAR ls: LONGINT);
BEGIN
  GetTag(f, s + 4 + 6 * i, tag); ls := s + U16(f, s + 8 + 6 * i)
END LangSys;

(* The language system at ls: its required feature's index, -1 if
   none, and its features' indexes *)
PROCEDURE RequiredFeature*(f: Font; ls: LONGINT): LONGINT;
  VAR v: LONGINT;
BEGIN
  v := U16(f, ls + 2);
  IF v = 0FFFFH THEN RETURN -1 ELSE RETURN v END
END RequiredFeature;

PROCEDURE LangSysFeatureCount*(f: Font; ls: LONGINT): LONGINT;
BEGIN RETURN U16(f, ls + 4)
END LangSysFeatureCount;

PROCEDURE LangSysFeature*(f: Font; ls, i: LONGINT): LONGINT;
BEGIN RETURN U16(f, ls + 6 + 2 * i)
END LangSysFeature;

(* The feature list at fl: its features, and feature i's tag and where
   its table is *)
PROCEDURE FeatureCount*(f: Font; fl: LONGINT): LONGINT;
BEGIN
  IF fl < 0 THEN RETURN 0 ELSE RETURN U16(f, fl) END
END FeatureCount;

PROCEDURE Feature*(f: Font; fl, i: LONGINT; VAR tag: ARRAY OF CHAR; VAR ft: LONGINT);
BEGIN
  GetTag(f, fl + 2 + 6 * i, tag); ft := fl + U16(f, fl + 6 + 6 * i)
END Feature;

(* The feature at ft: its lookups' indexes *)
PROCEDURE FeatureLookupCount*(f: Font; ft: LONGINT): LONGINT;
BEGIN RETURN U16(f, ft + 2)
END FeatureLookupCount;

PROCEDURE FeatureLookup*(f: Font; ft, i: LONGINT): LONGINT;
BEGIN RETURN U16(f, ft + 4 + 2 * i)
END FeatureLookup;

(* The lookup list at ll: its lookups, and where lookup i is *)
PROCEDURE LookupCount*(f: Font; ll: LONGINT): LONGINT;
BEGIN
  IF ll < 0 THEN RETURN 0 ELSE RETURN U16(f, ll) END
END LookupCount;

PROCEDURE Lookup*(f: Font; ll, i: LONGINT): LONGINT;
BEGIN RETURN ll + U16(f, ll + 2 + 2 * i)
END Lookup;

(* The lookup at l: its type, its flag, its subtables, and where
   subtable i is *)
PROCEDURE LookupType*(f: Font; l: LONGINT): LONGINT;
BEGIN RETURN U16(f, l)
END LookupType;

PROCEDURE LookupFlag*(f: Font; l: LONGINT): LONGINT;
BEGIN RETURN U16(f, l + 2)
END LookupFlag;

PROCEDURE SubtableCount*(f: Font; l: LONGINT): LONGINT;
BEGIN RETURN U16(f, l + 4)
END SubtableCount;

PROCEDURE Subtable*(f: Font; l, i: LONGINT): LONGINT;
BEGIN RETURN l + U16(f, l + 6 + 2 * i)
END Subtable;

(* An extension subtable (GSUB's type 7, GPOS's 9) at s: the type of
   the lookup it holds, and where its subtable is; FALSE if its format
   is not 1 *)
PROCEDURE Extension*(f: Font; s: LONGINT; VAR type, o: LONGINT): BOOLEAN;
BEGIN
  type := 0; o := -1;
  IF U16(f, s) # 1 THEN RETURN FALSE END;
  type := U16(f, s + 2); o := s + U32(f, s + 4);
  RETURN TRUE
END Extension;

(* Coverage tables *)

(* The coverage index of glyph g in the coverage table at c, -1 if it
   is not covered; by binary search, which the format's order allows *)
PROCEDURE CoverageIndex*(f: Font; c, g: LONGINT): LONGINT;
  VAR fmt, n, lo, hi, m, v, r: LONGINT;
BEGIN
  fmt := U16(f, c); n := U16(f, c + 2);
  lo := 0; hi := n;
  IF fmt = 1 THEN
    WHILE (lo < hi) & ~f.bad DO
      m := (lo + hi) DIV 2; v := U16(f, c + 4 + 2 * m);
      IF v = g THEN RETURN m
      ELSIF v < g THEN lo := m + 1
      ELSE hi := m
      END
    END
  ELSIF fmt = 2 THEN
    WHILE (lo < hi) & ~f.bad DO
      m := (lo + hi) DIV 2; r := c + 4 + 6 * m;
      IF g < U16(f, r) THEN hi := m
      ELSIF g > U16(f, r + 2) THEN lo := m + 1
      ELSE RETURN U16(f, r + 4) + g - U16(f, r)
      END
    END
  END;
  RETURN -1
END CoverageIndex;

(* The glyphs of the coverage table at c by coverage index: gs[i] is
   index i's glyph, -1 if no range gives it, for i below n *)
PROCEDURE Covered*(f: Font; c: LONGINT; VAR gs: Ints; VAR n: LONGINT);
  VAR fmt, k, i, r, s, e, x: LONGINT;
BEGIN
  fmt := U16(f, c); k := U16(f, c + 2); n := 0;
  IF fmt = 1 THEN
    NEW(gs, k + 1);
    FOR i := 0 TO k - 1 DO gs[i] := U16(f, c + 4 + 2 * i) END;
    n := k
  ELSIF fmt = 2 THEN
    FOR i := 0 TO k - 1 DO
      r := c + 4 + 6 * i; s := U16(f, r); e := U16(f, r + 2); x := U16(f, r + 4);
      IF x + e - s + 1 > n THEN n := x + e - s + 1 END
    END;
    NEW(gs, n + 1);
    FOR i := 0 TO n - 1 DO gs[i] := -1 END;
    FOR i := 0 TO k - 1 DO
      r := c + 4 + 6 * i; s := U16(f, r); e := U16(f, r + 2); x := U16(f, r + 4);
      WHILE s <= e DO gs[x] := s; INC(s); INC(x) END
    END
  ELSE NEW(gs, 1)
  END
END Covered;

(* The glyphs of the coverage table at c in the table's order, its
   ranges' one after another (for a table in the format's order, the
   order of Covered); FALSE if its format is neither 1 nor 2 *)
PROCEDURE CoverageList*(f: Font; c: LONGINT; VAR gs: Ints; VAR n: LONGINT): BOOLEAN;
  VAR fmt, k, i, r, s, e: LONGINT;
BEGIN
  fmt := U16(f, c); k := U16(f, c + 2); n := 0; NEW(gs, 16);
  IF fmt = 1 THEN
    NEW(gs, k + 1);
    FOR i := 0 TO k - 1 DO gs[i] := U16(f, c + 4 + 2 * i) END;
    n := k
  ELSIF fmt = 2 THEN
    FOR i := 0 TO k - 1 DO
      r := c + 4 + 6 * i; s := U16(f, r); e := U16(f, r + 2);
      WHILE s <= e DO
        IF n = LEN(gs^) THEN gs := Grow(gs) END;
        gs[n] := s; INC(n); INC(s)
      END
    END
  ELSE RETURN FALSE
  END;
  RETURN TRUE
END CoverageList;

(* Class definitions *)

(* The class of glyph g in the class definition at c, 0 if none; by
   binary search of format 2's ranges, which the format sorts *)
PROCEDURE ClassOf*(f: Font; c, g: LONGINT): LONGINT;
  VAR fmt, n, lo, hi, m, r: LONGINT;
BEGIN
  fmt := U16(f, c);
  IF fmt = 1 THEN
    lo := U16(f, c + 2); n := U16(f, c + 4);
    IF (g >= lo) & (g < lo + n) THEN RETURN U16(f, c + 6 + 2 * (g - lo)) END
  ELSIF fmt = 2 THEN
    n := U16(f, c + 2); lo := 0; hi := n;
    WHILE (lo < hi) & ~f.bad DO
      m := (lo + hi) DIV 2; r := c + 4 + 6 * m;
      IF g < U16(f, r) THEN hi := m
      ELSIF g > U16(f, r + 2) THEN lo := m + 1
      ELSE RETURN U16(f, r + 4)
      END
    END
  END;
  RETURN 0
END ClassOf;

(* Format 2's ranges, in the class definition at c, and range i's
   glyphs start to end and their class *)
PROCEDURE ClassRanges*(f: Font; c: LONGINT): LONGINT;
BEGIN RETURN U16(f, c + 2)
END ClassRanges;

PROCEDURE ClassRange*(f: Font; c, i: LONGINT; VAR start, end, class: LONGINT);
  VAR r: LONGINT;
BEGIN
  r := c + 4 + 6 * i;
  start := U16(f, r); end := U16(f, r + 2); class := U16(f, r + 4)
END ClassRange;

(* The glyphs that the class definition at c gives a class, gs[i] in
   class cs[i], for i below n, in the table's order: format 1's array,
   class 0 included, or format 2's ranges, one after another; FALSE if
   its format is neither 1 nor 2 *)
PROCEDURE ClassList*(f: Font; c: LONGINT; VAR gs, cs: Ints; VAR n: LONGINT): BOOLEAN;
  VAR fmt, k, i, s, e, v: LONGINT;
BEGIN
  fmt := U16(f, c); n := 0; NEW(gs, 16); NEW(cs, 16);
  IF fmt = 1 THEN
    s := U16(f, c + 2); k := U16(f, c + 4);
    NEW(gs, k + 1); NEW(cs, k + 1);
    FOR i := 0 TO k - 1 DO gs[i] := s + i; cs[i] := U16(f, c + 6 + 2 * i) END;
    n := k
  ELSIF fmt = 2 THEN
    k := ClassRanges(f, c);
    FOR i := 0 TO k - 1 DO
      ClassRange(f, c, i, s, e, v);
      WHILE s <= e DO
        IF n = LEN(gs^) THEN gs := Grow(gs); cs := Grow(cs) END;
        gs[n] := s; cs[n] := v; INC(n); INC(s)
      END
    END
  ELSE RETURN FALSE
  END;
  RETURN TRUE
END ClassList;

(* Value records *)

(* The number of bytes of a value record of format v *)
PROCEDURE ValueSize*(v: LONGINT): LONGINT;
  VAR n: LONGINT;
BEGIN
  n := 0;
  WHILE v # 0 DO
    IF ODD(v) THEN INC(n, 2) END;
    v := v DIV 2
  END;
  RETURN n
END ValueSize;

(* The field bit (xPlacement, yPlacement, xAdvance or yAdvance) of the
   value record of format v at r, 0 if it has none *)
PROCEDURE ValueField*(f: Font; v, r, bit: LONGINT): LONGINT;
BEGIN
  IF ODD(v DIV bit) THEN RETURN S16(f, r + ValueSize(v MOD bit))
  ELSE RETURN 0
  END
END ValueField;

(* Pair adjustment (GPOS lookup type 2) *)

(* The pair adjustment subtable at s: its format, its value records'
   formats, and its coverage table *)
PROCEDURE PairFormats*(f: Font; s: LONGINT; VAR format, v1, v2, cov: LONGINT);
BEGIN
  format := U16(f, s); cov := s + U16(f, s + 2);
  v1 := U16(f, s + 4); v2 := U16(f, s + 6)
END PairFormats;

(* Format 1's pair sets, in coverage index order, and where set i is *)
PROCEDURE PairSetCount*(f: Font; s: LONGINT): LONGINT;
BEGIN RETURN U16(f, s + 8)
END PairSetCount;

PROCEDURE PairSet*(f: Font; s, i: LONGINT): LONGINT;
BEGIN RETURN s + U16(f, s + 10 + 2 * i)
END PairSet;

(* The pair set at ps, of the subtable at s: its records, and record
   i's second glyph and where its two value records are *)
PROCEDURE PairCount*(f: Font; ps: LONGINT): LONGINT;
BEGIN RETURN U16(f, ps)
END PairCount;

PROCEDURE PairRecord*(f: Font; s, ps, i: LONGINT; VAR second, r1, r2: LONGINT);
  VAR fmt, v1, v2, cov, r: LONGINT;
BEGIN
  PairFormats(f, s, fmt, v1, v2, cov);
  r := ps + 2 + (2 + ValueSize(v1) + ValueSize(v2)) * i;
  second := U16(f, r); r1 := r + 2; r2 := r1 + ValueSize(v1)
END PairRecord;

(* Format 2's class definitions, and their numbers of classes *)
PROCEDURE PairClasses*(f: Font; s: LONGINT; VAR cd1, cd2, n1, n2: LONGINT);
BEGIN
  cd1 := s + U16(f, s + 8); cd2 := s + U16(f, s + 10);
  n1 := U16(f, s + 12); n2 := U16(f, s + 14)
END PairClasses;

(* Format 2's value records for classes c1 and c2 *)
PROCEDURE ClassPairValue*(f: Font; s, c1, c2: LONGINT; VAR r1, r2: LONGINT);
  VAR fmt, v1, v2, cov, cd1, cd2, n1, n2: LONGINT;
BEGIN
  PairFormats(f, s, fmt, v1, v2, cov);
  PairClasses(f, s, cd1, cd2, n1, n2);
  r1 := s + 16 + (c1 * n2 + c2) * (ValueSize(v1) + ValueSize(v2));
  r2 := r1 + ValueSize(v1)
END ClassPairValue;

(* The value records, of formats v1 and v2, at r1 and r2, that the
   pair adjustment subtable at s, of format 1 or 2, gives glyphs a and
   b, and whether it gives them any: format 1's by binary search of the
   pair set, which the format sorts *)
PROCEDURE PairPos*(f: Font; s, a, b: LONGINT; VAR v1, r1, v2, r2: LONGINT): BOOLEAN;
  VAR fmt, cov, ci, ps, lo, hi, m, g, cd1, cd2, n1, n2, c1, c2: LONGINT;
BEGIN
  PairFormats(f, s, fmt, v1, v2, cov);
  r1 := -1; r2 := -1;
  IF (fmt # 1) & (fmt # 2) THEN RETURN FALSE END;
  ci := CoverageIndex(f, cov, a);
  IF ci < 0 THEN RETURN FALSE END;
  IF fmt = 1 THEN
    IF ci >= PairSetCount(f, s) THEN RETURN FALSE END;
    ps := PairSet(f, s, ci);
    lo := 0; hi := PairCount(f, ps);
    WHILE (lo < hi) & ~f.bad DO
      m := (lo + hi) DIV 2; PairRecord(f, s, ps, m, g, r1, r2);
      IF g = b THEN RETURN TRUE
      ELSIF g < b THEN lo := m + 1
      ELSE hi := m
      END
    END;
    r1 := -1; r2 := -1;
    RETURN FALSE
  ELSE
    PairClasses(f, s, cd1, cd2, n1, n2);
    c1 := ClassOf(f, cd1, a); c2 := ClassOf(f, cd2, b);
    IF (c1 >= n1) OR (c2 >= n2) THEN RETURN FALSE END;
    ClassPairValue(f, s, c1, c2, r1, r2);
    RETURN TRUE
  END
END PairPos;

(* Single substitution (GSUB lookup type 1) *)

(* The subtable at s: its format, its coverage table, and format 1's
   delta (as it is stored, 0 to 65535) or format 2's number of glyphs *)
PROCEDURE SingleFormat*(f: Font; s: LONGINT; VAR format, cov, n: LONGINT);
BEGIN
  format := U16(f, s); cov := s + U16(f, s + 2); n := U16(f, s + 4)
END SingleFormat;

(* Format 2's substitute i *)
PROCEDURE SingleSubstAt*(f: Font; s, i: LONGINT): LONGINT;
BEGIN RETURN U16(f, s + 6 + 2 * i)
END SingleSubstAt;

(* The glyph that the subtable at s, of format 1 or 2, gives glyph g,
   -1 if it gives none: format 1's g plus its delta, modulo 65536, as
   the specification has it *)
PROCEDURE SingleSubst*(f: Font; s, g: LONGINT): LONGINT;
  VAR fmt, cov, n, ci: LONGINT;
BEGIN
  SingleFormat(f, s, fmt, cov, n);
  IF (fmt # 1) & (fmt # 2) THEN RETURN -1 END;
  ci := CoverageIndex(f, cov, g);
  IF ci < 0 THEN RETURN -1
  ELSIF fmt = 1 THEN RETURN (g + n) MOD 65536
  ELSIF ci < n THEN RETURN SingleSubstAt(f, s, ci)
  ELSE RETURN -1
  END
END SingleSubst;

(* Ligature substitution (GSUB lookup type 4) *)

(* The subtable at s: its format and coverage table, its ligature
   sets, in coverage index order, and where set i is *)
PROCEDURE LigatureFormat*(f: Font; s: LONGINT; VAR format, cov: LONGINT);
BEGIN
  format := U16(f, s); cov := s + U16(f, s + 2)
END LigatureFormat;

PROCEDURE LigatureSetCount*(f: Font; s: LONGINT): LONGINT;
BEGIN RETURN U16(f, s + 4)
END LigatureSetCount;

PROCEDURE LigatureSet*(f: Font; s, i: LONGINT): LONGINT;
BEGIN RETURN s + U16(f, s + 6 + 2 * i)
END LigatureSet;

(* The ligature set at set: its ligatures, and where ligature j is *)
PROCEDURE LigatureCount*(f: Font; set: LONGINT): LONGINT;
BEGIN RETURN U16(f, set)
END LigatureCount;

PROCEDURE Ligature*(f: Font; set, j: LONGINT): LONGINT;
BEGIN RETURN set + U16(f, set + 2 + 2 * j)
END Ligature;

(* The ligature at l: its glyph, its number of components, the first
   (the set's covered glyph) included, and component i, from 1 *)
PROCEDURE LigatureGlyph*(f: Font; l: LONGINT): LONGINT;
BEGIN RETURN U16(f, l)
END LigatureGlyph;

PROCEDURE LigatureComponents*(f: Font; l: LONGINT): LONGINT;
BEGIN RETURN U16(f, l + 2)
END LigatureComponents;

PROCEDURE LigatureComponent*(f: Font; l, i: LONGINT): LONGINT;
BEGIN RETURN U16(f, l + 2 + 2 * i)
END LigatureComponent;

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
