///|
#derive(Debug, Eq)
pub(all) struct GroupPair {
  code : Int32
  value : String
  line : Int32
}

///|
#derive(Debug, Eq)
pub(all) struct ParseIssue {
  code : String
  line : Int32
  message : String
}

///|
#derive(Debug, Eq)
pub(all) struct Tokenized {
  pairs : Array[GroupPair]
  issues : Array[ParseIssue]
}

///|
fn split_lines(input : String) -> Array[String] {
  let chars = input.to_array()
  let n = chars.length()
  let mut i = if n > 0 && chars[0] == '\u{FEFF}' { 1 } else { 0 }
  let lines : Array[String] = []
  let mut buf = StringBuilder()
  let mut has_content = false
  while i < n {
    let c = chars[i]
    if c == '\r' && i + 1 < n && chars[i + 1] == '\n' {
      lines.push(buf.to_string())
      buf = StringBuilder()
      has_content = false
      i += 2
    } else if c == '\n' {
      lines.push(buf.to_string())
      buf = StringBuilder()
      has_content = false
      i += 1
    } else {
      buf.write_char(c)
      has_content = true
      i += 1
    }
  }
  if has_content {
    lines.push(buf.to_string())
  }
  lines
}

///|
fn parse_group_code(raw : String) -> Int32? {
  let chars = raw.to_array()
  let mut start = 0
  let mut end = chars.length()
  while start < end && (chars[start] == ' ' || chars[start] == '\t') {
    start += 1
  }
  while end > start && (chars[end - 1] == ' ' || chars[end - 1] == '\t') {
    end -= 1
  }
  if start >= end {
    return None
  }
  let mut neg = false
  if chars[start] == '-' {
    neg = true
    start += 1
  } else if chars[start] == '+' {
    start += 1
  }
  if start >= end {
    return None
  }
  let mut acc = 0
  for i = start; i < end; i = i + 1 {
    let d = chars[i].to_int() - '0'.to_int()
    if d < 0 ||
      d > 9 ||
      acc < -214748364 ||
      (acc == -214748364 && d > (if neg { 8 } else { 7 })) {
      return None
    }
    acc = acc * 10 - d
  }
  Some(if neg { acc } else { -acc })
}

///|
pub fn tokenize_dxf(input : String) -> Tokenized {
  if input.has_prefix("AutoCAD Binary DXF\r\n\u{1a}\u{00}") {
    return {
      pairs: [],
      issues: [
        { code: "BINARY_DXF", line: 1, message: "Binary DXF is not supported", },
      ],
    }
  }
  let lines = split_lines(input)
  let pairs : Array[GroupPair] = []
  let issues : Array[ParseIssue] = []
  let mut i = 0
  while i < lines.length() {
    let code_line = i + 1
    if i + 1 >= lines.length() {
      issues.push({
        code: "DANGLING_CODE",
        line: code_line,
        message: "Dangling group code without value",
      })
      break
    }
    match parse_group_code(lines[i]) {
      Some(code) => pairs.push({ code, value: lines[i + 1], line: code_line, })
      None =>
        issues.push({
          code: "INVALID_CODE",
          line: code_line,
          message: "Invalid group code: " + lines[i],
        })
    }
    i += 2
  }
  { pairs, issues, }
}

///|
test "valid pairs and blank/whitespace values" {
  let r = tokenize_dxf("0\nSECTION\n2\n\n1\n  keep  \n")
  assert_eq(r.issues.length(), 0)
  assert_eq(r.pairs, [
    { code: 0, value: "SECTION", line: 1, },
    { code: 2, value: "", line: 3, },
    { code: 1, value: "  keep  ", line: 5, },
  ])
}

///|
test "bom and crlf" {
  let r = tokenize_dxf("\u{FEFF} 0 \r\nEOF\r\n")
  assert_eq(r.issues.length(), 0)
  assert_eq(r.pairs, [{ code: 0, value: "EOF", line: 1, }])
}

///|
test "bad code keeps pair alignment and odd line reports dangling" {
  let r = tokenize_dxf("bad\nskip_me\n0\nEOF\n99")
  assert_eq(r.pairs, [{ code: 0, value: "EOF", line: 3, }])
  assert_eq(r.issues.length(), 2)
  assert_eq(r.issues[0].code, "INVALID_CODE")
  assert_eq(r.issues[0].line, 1)
  assert_eq(r.issues[1].code, "DANGLING_CODE")
  assert_eq(r.issues[1].line, 5)
}

///|
test "binary dxf sentinel rejected" {
  let r = tokenize_dxf("AutoCAD Binary DXF\r\n\u{1a}\u{00}rest")
  assert_eq(r.pairs.length(), 0)
  assert_eq(r.issues.length(), 1)
  assert_eq(r.issues[0].code, "BINARY_DXF")
}

///|
test "group-code overflow cannot wrap" {
  let r = tokenize_dxf(
    "2147483648\nskip\n-2147483649\nskip\n2147483647\na\n-2147483648\nb\n0\nEOF\n",
  )
  assert_eq(r.issues.length(), 2)
  assert_eq(r.pairs.length(), 3)
  assert_eq(r.pairs[0].code, 2147483647)
  assert_eq(r.pairs[1].code, -2147483648)
  assert_eq(r.pairs[2].line, 9)
}

///|
test "empty input and no terminal newline" {
  let empty = tokenize_dxf("")
  assert_eq(empty.pairs.length(), 0)
  assert_eq(empty.issues.length(), 0)
  let last_pair = tokenize_dxf("0\nEOF")
  assert_eq(last_pair.pairs.length(), 1)
  assert_eq(last_pair.issues.length(), 0)
}
