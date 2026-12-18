MODULE OpenTypeAglTest;
(* Tests of OpenTypeAgl (PLAN.md, Phase 4): Unicode, and the entries
   Entry gives, against glyphlist.txt's own lines: 4281 names, 81 of
   them sequences, in byte order, each entry's code the one Unicode
   gives for its name. *)

IMPORT Out, Agl := OpenTypeAgl;

VAR failed: BOOLEAN;

PROCEDURE Check(ok: BOOLEAN; what: ARRAY OF CHAR);
BEGIN
  IF ok THEN Out.String("ok   - ") ELSE Out.String("FAIL - "); failed := TRUE END;
  Out.String(what); Out.Ln
END Check;

(* Whether a < b, as bytes *)
PROCEDURE Less(VAR a, b: ARRAY OF CHAR): BOOLEAN;
  VAR i: LONGINT;
BEGIN
  i := 0;
  WHILE (a[i] = b[i]) & (a[i] # 0X) DO INC(i) END;
  RETURN a[i] < b[i]
END Less;

PROCEDURE Show(i: LONGINT);
  VAR s: ARRAY 40 OF CHAR; c: LONGINT; single: BOOLEAN;
BEGIN
  single := Agl.Entry(i, s, c);
  Out.String("  "); Out.Int(i, 0); Out.String(" "); Out.String(s); Out.String(" ");
  Out.Hex(c); IF ~single THEN Out.String(" sequence") END; Out.Ln
END Show;

PROCEDURE Entries;
  VAR i, c, seqs: LONGINT; s, prev: ARRAY 40 OF CHAR;
    ordered, agree: BOOLEAN;
BEGIN
  ordered := TRUE; agree := TRUE; seqs := 0; prev := "";
  FOR i := 0 TO Agl.Count - 1 DO
    IF ~Agl.Entry(i, s, c) THEN INC(seqs) END;
    IF (i > 0) & ~Less(prev, s) THEN ordered := FALSE END;
    IF Agl.Unicode(s) # c THEN agree := FALSE END;
    prev := s
  END;
  Check(Agl.Count = 4281, "4281 names");
  Check(seqs = 81, "81 of them sequences");
  Check(ordered, "the names in byte order, none twice");
  Check(agree, "each entry's code the one Unicode gives");
  Out.String("the first, the last, and some between:"); Out.Ln;
  Show(0); Show(1); Show(Agl.Count - 1);
  FOR i := 0 TO Agl.Count - 1 DO
    IF Agl.Entry(i, s, c) THEN
      IF (s = "adotbelow") OR (s = "hyphen") OR (s = "Delta") THEN Show(i) END
    ELSIF (s = "dalethatafpatah") THEN Show(i)
    END
  END
END Entries;

BEGIN
  failed := FALSE;
  Check(Agl.Unicode("adotbelow") = 1EA1H, "adotbelow is U+1EA1");
  Check(Agl.Unicode("dalethatafpatah") = 5D3H, "dalethatafpatah's first is U+05D3");
  Check(Agl.Unicode("nosuchglyph") = -1, "nosuchglyph is not in the list");
  Check(Agl.Unicode("") = -1, "nor is the empty name");
  Entries;
  IF failed THEN Out.String("FAIL - OpenTypeAglTest"); Out.Ln END
END OpenTypeAglTest.
