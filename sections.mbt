///|
#derive(Debug, Eq)
pub(all) struct DxfSection {
  name : String
  line : Int32
  groups : Array[GroupPair]
}

///|
#derive(Debug, Eq)
pub(all) struct DxfSections {
  sections : Array[DxfSection]
  issues : Array[ParseIssue]
}

///|
fn is_ascii_space(c : Char) -> Bool {
  c == ' ' || c == '\t' || c == '\r' || c == '\n'
}

///|
fn trim_ascii(s : String) -> String {
  let chars : Array[Char] = []
  for c in s {
    chars.push(c)
  }
  let mut start = 0
  let mut end = chars.length()
  while start < end && is_ascii_space(chars[start]) {
    start += 1
  }
  while end > start && is_ascii_space(chars[end - 1]) {
    end -= 1
  }
  let buf = StringBuilder()
  let mut i = start
  while i < end {
    buf.write_char(chars[i])
    i += 1
  }
  buf.to_string()
}

///|
fn ascii_upper_char(c : Char) -> Char {
  match c {
    'a' => 'A'
    'b' => 'B'
    'c' => 'C'
    'd' => 'D'
    'e' => 'E'
    'f' => 'F'
    'g' => 'G'
    'h' => 'H'
    'i' => 'I'
    'j' => 'J'
    'k' => 'K'
    'l' => 'L'
    'm' => 'M'
    'n' => 'N'
    'o' => 'O'
    'p' => 'P'
    'q' => 'Q'
    'r' => 'R'
    's' => 'S'
    't' => 'T'
    'u' => 'U'
    'v' => 'V'
    'w' => 'W'
    'x' => 'X'
    'y' => 'Y'
    'z' => 'Z'
    _ => c
  }
}

///|
fn normalize_keyword(s : String) -> String {
  let trimmed = trim_ascii(s)
  let buf = StringBuilder()
  for c in trimmed {
    buf.write_char(ascii_upper_char(c))
  }
  buf.to_string()
}

///|
// MoonBit's core casing only covers ASCII. Keep uncertain Unicode names out
// of unmatched-name heuristics instead of claiming AutoCAD collation.
fn contains_non_ascii(s : String) -> Bool {
  for ch in s {
    if ch.to_int() > 127 {
      return true
    }
  }
  false
}

///|
pub fn parse_sections(input : Tokenized) -> DxfSections {
  let sections : Array[DxfSection] = []
  let issues : Array[ParseIssue] = []
  for issue in input.issues {
    issues.push(issue)
  }
  // The tokenizer deliberately did not tokenize a recognized binary DXF.
  // Do not infer missing text-format structure from an unsupported format.
  if input.pairs.is_empty() {
    for issue in input.issues {
      if issue.code == "BINARY_DXF" {
        return { sections, issues, }
      }
    }
  }
  let pairs = input.pairs
  let len = pairs.length()
  let mut current : DxfSection? = None
  let mut saw_eof = false
  let mut i = 0
  while i < len {
    let pair = pairs[i]
    if pair.code == 0 {
      let kw = normalize_keyword(pair.value)
      if kw == "SECTION" {
        match current {
          Some(sec) => {
            issues.push({
              code: "NESTED_SECTION",
              line: pair.line,
              message: "Nested SECTION before ENDSEC; closing previous section",
            })
            sections.push(sec)
            current = None
          }
          None => ()
        }
        let mut name_index = i + 1
        while name_index < len && pairs[name_index].code == 999 {
          name_index += 1
        }
        if name_index < len && pairs[name_index].code == 2 {
          let raw_name = trim_ascii(pairs[name_index].value)
          let key = normalize_keyword(raw_name)
          let name = match key {
            "HEADER"
            | "CLASSES"
            | "TABLES"
            | "BLOCKS"
            | "ENTITIES"
            | "OBJECTS"
            | "THUMBNAILIMAGE"
            | "ACDSDATA" => key
            _ => raw_name
          }
          if name == "" {
            issues.push({
              code: "MISSING_SECTION_NAME",
              line: pairs[name_index].line,
              message: "Blank section name",
            })
          }
          current = Some({ name, line: pair.line, groups: [], })
          i = name_index + 1
        } else {
          issues.push({
            code: "MISSING_SECTION_NAME",
            line: pair.line,
            message: "Expected group 2 section name immediately after SECTION",
          })
          current = Some({ name: "", line: pair.line, groups: [], })
          i += 1
        }
        continue
      } else if kw == "ENDSEC" {
        match current {
          Some(sec) => {
            sections.push(sec)
            current = None
          }
          None =>
            issues.push({
              code: "STRAY_ENDSEC",
              line: pair.line,
              message: "Unexpected ENDSEC outside of a SECTION",
            })
        }
        i += 1
        continue
      } else if kw == "EOF" {
        match current {
          Some(sec) => {
            issues.push({
              code: "UNTERMINATED_SECTION",
              line: sec.line,
              message: "Section was not terminated by ENDSEC before EOF",
            })
            sections.push(sec)
            current = None
          }
          None => ()
        }
        saw_eof = true
        i += 1
        while i < len && pairs[i].code == 999 {
          i += 1
        }
        if i < len {
          issues.push({
            code: "DATA_AFTER_EOF",
            line: pairs[i].line,
            message: "Unexpected data after EOF",
          })
        }
        break
      }
    }
    match current {
      Some(sec) => sec.groups.push(pair)
      None =>
        if pair.code != 999 {
          issues.push({
            code: "UNEXPECTED_OUTSIDE_SECTION",
            line: pair.line,
            message: "Unexpected group pair outside of a SECTION",
          })
        }
    }
    i += 1
  }
  match current {
    Some(sec) => {
      issues.push({
        code: "UNTERMINATED_SECTION",
        line: sec.line,
        message: "Section was not terminated by ENDSEC before end of input",
      })
      sections.push(sec)
    }
    None => ()
  }
  if !saw_eof {
    let eof_line = if len > 0 { pairs[len - 1].line } else { 1 }
    issues.push({
      code: "MISSING_EOF",
      line: eof_line,
      message: "Missing group 0 EOF marker",
    })
  }
  { sections, issues, }
}

///|
test "parse_sections valid document preserves inner groups and ignores outer 999" {
  let dxf = "999\nouter comment\n0\n section \n2\nHEADER\n9\n$ACADVER\n1\nAC1015\n0\nendsec\n0\neof\n"
  let res = parse_sections(tokenize_dxf(dxf))
  assert_eq(res.issues.length(), 0)
  assert_eq(res.sections.length(), 1)
  assert_eq(res.sections[0].name, "HEADER")
  assert_eq(res.sections[0].line, 3)
  assert_eq(res.sections[0].groups.length(), 2)
  assert_eq(res.sections[0].groups[0], { code: 9, value: "$ACADVER", line: 7, })
  assert_eq(res.sections[0].groups[1], { code: 1, value: "AC1015", line: 9, })
}

///|
test "parse_sections allows empty optional sections without error" {
  let dxf = "0\nSECTION\n2\nTABLES\n0\nENDSEC\n0\nSECTION\n2\nENTITIES\n0\nENDSEC\n0\nEOF\n"
  let res = parse_sections(tokenize_dxf(dxf))
  assert_eq(res.issues.length(), 0)
  assert_eq(res.sections.length(), 2)
  assert_eq(res.sections[0].name, "TABLES")
  assert_eq(res.sections[0].groups.length(), 0)
  assert_eq(res.sections[1].name, "ENTITIES")
  assert_eq(res.sections[1].groups.length(), 0)
}

///|
test "parse_sections preserves unknown section names" {
  let dxf = "0\nSECTION\n2\nCUSTOM_VENDOR\n999\ninner comment\n1\n  keep spaces  \n0\nENDSEC\n0\nEOF\n"
  let res = parse_sections(tokenize_dxf(dxf))
  assert_eq(res.issues.length(), 0)
  assert_eq(res.sections.length(), 1)
  assert_eq(res.sections[0].name, "CUSTOM_VENDOR")
  assert_eq(res.sections[0].groups.length(), 2)
  assert_eq(res.sections[0].groups[0].code, 999)
  assert_eq(res.sections[0].groups[1].value, "  keep spaces  ")
}

///|
test "parse_sections recovers from stray endsec, missing name, nesting, and truncation" {
  let input : Tokenized = {
    pairs: [
      { code: 0, value: "ENDSEC", line: 1, },
      { code: 0, value: "SECTION", line: 3, },
      { code: 1, value: "orphan", line: 5, },
      { code: 0, value: "SECTION", line: 7, },
      { code: 2, value: "ENTITIES", line: 9, },
      { code: 0, value: "LINE", line: 11, },
    ],
    issues: [],
  }
  let res = parse_sections(input)
  assert_eq(res.sections.length(), 2)
  assert_eq(res.sections[0].name, "")
  assert_eq(res.sections[0].groups.length(), 1)
  assert_eq(res.sections[1].name, "ENTITIES")
  assert_eq(res.sections[1].groups.length(), 1)
  assert_eq(res.issues.length(), 5)
  assert_eq(res.issues[0].code, "STRAY_ENDSEC")
  assert_eq(res.issues[1].code, "MISSING_SECTION_NAME")
  assert_eq(res.issues[2].code, "NESTED_SECTION")
  assert_eq(res.issues[3].code, "UNTERMINATED_SECTION")
  assert_eq(res.issues[4].code, "MISSING_EOF")
}

///|
test "parse_sections diagnoses data after eof and unterminated section at eof" {
  let input : Tokenized = {
    pairs: [
      { code: 0, value: "SECTION", line: 1, },
      { code: 2, value: "HEADER", line: 3, },
      { code: 0, value: "EOF", line: 5, },
      { code: 0, value: "SECTION", line: 7, },
    ],
    issues: [],
  }
  let res = parse_sections(input)
  assert_eq(res.sections.length(), 1)
  assert_eq(res.sections[0].name, "HEADER")
  assert_eq(res.issues.length(), 2)
  assert_eq(res.issues[0].code, "UNTERMINATED_SECTION")
  assert_eq(res.issues[1].code, "DATA_AFTER_EOF")
}

///|
test "parse_sections copies tokenizer issues without mutating input" {
  let input : Tokenized = {
    pairs: [
      { code: 0, value: "SECTION", line: 1, },
      { code: 2, value: "HEADER", line: 3, },
      { code: 0, value: "ENDSEC", line: 5, },
    ],
    issues: [{ code: "TOK_WARN", line: 1, message: "from tokenizer", }],
  }
  let res = parse_sections(input)
  assert_eq(input.issues.length(), 1)
  assert_eq(res.issues.length(), 2)
  assert_eq(res.issues[0].code, "TOK_WARN")
  assert_eq(res.issues[1].code, "MISSING_EOF")
}

///|
test "known section names are canonical, unknown names preserve spelling, blank names diagnosed" {
  let res = parse_sections(
    tokenize_dxf(
      "0\nSECTION\n2\n entities \n0\nENDSEC\n0\nSECTION\n2\nVendor_x\n0\nENDSEC\n0\nSECTION\n2\n   \n0\nENDSEC\n0\nEOF\n",
    ),
  )
  assert_eq(res.sections.length(), 3)
  assert_eq(res.sections[0].name, "ENTITIES")
  assert_eq(res.sections[1].name, "Vendor_x")
  assert_eq(res.sections[2].name, "")
  assert_eq(res.issues.length(), 1)
  assert_eq(res.issues[0].code, "MISSING_SECTION_NAME")
  assert_eq(res.issues[0].line, 15)
}

///|
test "synthetic drawing keeps all four sections and both entity records" {
  let res = parse_sections(
    tokenize_dxf(
      "0\nSECTION\n2\nHEADER\n9\n$ACADVER\n1\nAC1015\n0\nENDSEC\n0\nSECTION\n2\nTABLES\n0\nTABLE\n2\nLAYER\n70\n3\n0\nLAYER\n5\n10\n2\n0\n70\n0\n62\n7\n6\nCONTINUOUS\n370\n-3\n0\nLAYER\n5\n11\n2\nCUT\n70\n0\n62\n1\n6\nCONTINUOUS\n370\n25\n0\nLAYER\n5\n12\n2\nNOT_USED\n70\n0\n62\n2\n6\nCONTINUOUS\n370\n-3\n0\nENDTAB\n0\nENDSEC\n0\nSECTION\n2\nBLOCKS\n0\nENDSEC\n0\nSECTION\n2\nENTITIES\n0\nLINE\n5\n20\n8\nCUT\n10\n0\n20\n0\n30\n0\n11\n100\n21\n0\n31\n0\n370\n-1\n0\nCIRCLE\n5\n21\n8\n0\n10\n50\n20\n50\n30\n0\n40\n10\n370\n-1\n0\nENDSEC\n0\nEOF\n",
    ),
  )
  assert_eq(res.issues.length(), 0)
  assert_eq(res.sections.length(), 4)
  assert_eq(res.sections[0].name, "HEADER")
  assert_eq(res.sections[1].name, "TABLES")
  assert_eq(res.sections[2].name, "BLOCKS")
  assert_eq(res.sections[3].name, "ENTITIES")
  let entities = res.sections[3].groups.filter(fn(p) { p.code == 0 })
  assert_eq(entities.length(), 2)
  assert_eq(entities[0].value, "LINE")
  assert_eq(entities[1].value, "CIRCLE")
}

///|
test "comments between SECTION and group 2 and after EOF preserve real lines" {
  let r = parse_sections(tokenize_dxf("0\nSECTION\n999\nnote\n2\nENTITIES\n0\nENDSEC\n0\nEOF\n999\ntrailing\n"))
  assert_eq(r.issues.length(), 0)
  assert_eq(r.sections[0].name, "ENTITIES")
  assert_eq(r.sections[0].line, 1)
}

///|
test "unsupported binary DXF reports only its format issue" {
  let r = parse_sections(tokenize_dxf("AutoCAD Binary DXF\r\n\u{1a}\u{00}"))
  assert_eq(r.sections.length(), 0)
  assert_eq(r.issues.length(), 1)
  assert_eq(r.issues[0].code, "BINARY_DXF")
}
