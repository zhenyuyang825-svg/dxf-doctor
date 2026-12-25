///|
#derive(Debug)
pub(all) struct DxfReport {
  source_name : String
  entity_counts : Map[String, Int32]
  block_entity_counts : Map[String, Int32]
  issues : Array[InspectionIssue]
}

///|
fn diagnostic_section_index(sections : DxfSections) -> Map[Int32, String] {
  let result : Map[Int32, String] = Map([])
  for sec in sections.sections {
    result[sec.line] = sec.name
    for pair in sec.groups {
      result[pair.line] = sec.name
    }
  }
  result
}

///|
pub fn inspect_dxf(
  source_name : String,
  text : String,
  layer_allowlist : Array[String],
) -> DxfReport {
  inspect_dxf_with_options(
    source_name,
    text,
    layer_allowlist,
    [],
    default_dimension_tolerance,
  )
}

///|
pub fn inspect_dxf_with_options(
  source_name : String,
  text : String,
  layer_allowlist : Array[String],
  layer_prefixes : Array[String],
  dimension_tolerance : Double,
) -> DxfReport {
  inspect_dxf_with_expectations(
    source_name,
    text,
    layer_allowlist,
    layer_prefixes,
    dimension_tolerance,
    [],
  )
}

///|
pub fn inspect_dxf_with_expectations(
  source_name : String,
  text : String,
  layer_allowlist : Array[String],
  layer_prefixes : Array[String],
  dimension_tolerance : Double,
  dimension_expectations : Array[DimensionExpectation],
) -> DxfReport {
  let sections = parse_sections(tokenize_dxf(text))
  let entities = parse_entities(sections)
  let layers = parse_layers(sections)
  let entity_counts : Map[String, Int32] = Map([])
  let block_entity_counts : Map[String, Int32] = Map([])
  for entity in entities.entities {
    if entity.kind == "" {
      continue
    }
    let target = if entity.in_block {
      block_entity_counts
    } else {
      entity_counts
    }
    target[entity.kind] = target.get_or_default(entity.kind, 0) + 1
  }
  let issues : Array[InspectionIssue] = []
  let locations : Map[Int32, String] = if sections.issues.is_empty() &&
    entities.issues.is_empty() &&
    layers.issues.is_empty() {
    Map([])
  } else {
    diagnostic_section_index(sections)
  }
  let seen : Map[String, Bool] = Map([])
  for chain in [sections.issues, entities.issues, layers.issues] {
    for item in chain {
      let key = "\{item.code}:\{item.line}:\{item.message}"
      if seen.get(key) is Some(true) {
        continue
      }
      seen[key] = true
      issues.push({
        rule_id: item.code,
        severity: "error",
        category: "P0",
        message: item.message,
        section: locations.get_or_default(item.line, "UNKNOWN"),
        line: item.line,
        entity_handle: None,
        layer: None,
        group_code: None,
        raw_value: None,
        expected: "Valid supported ASCII DXF structure",
        actual: item.message,
        suggestion: "Review the source group and nearby structure; do not modify the drawing automatically.",
      })
    }
  }
  let semantic = inspect_records(sections, entities, layers, layer_allowlist)
  if sections.issues.is_empty() &&
    entities.issues.is_empty() &&
    layers.issues.is_empty() {
    for issue in inspect_layer_prefixes(layers, layer_prefixes, layer_allowlist) {
      semantic.push(issue)
    }
    for issue in inspect_duplicate_dimensions(entities, dimension_tolerance) {
      semantic.push(issue)
    }
    for
      issue in inspect_dimension_expectations(
        sections, entities, dimension_expectations,
      ) {
      semantic.push(issue)
    }
  }
  for issue in semantic {
    issues.push(issue)
  }
  { source_name, entity_counts, block_entity_counts, issues, }
}

///|
fn json_opt_string(value : String?) -> Json {
  match value {
    Some(s) => Json::string(s)
    None => Json::null()
  }
}

///|
fn json_opt_int(value : Int32?) -> Json {
  match value {
    Some(n) => Json::number(n.to_double())
    None => Json::null()
  }
}

///|
fn json_counts(counts : Map[String, Int32]) -> Json {
  let result : Map[String, Json] = Map([])
  let names = counts.keys().to_array()
  names.sort()
  for name in names {
    result[name] = Json::number(counts.get_or_default(name, 0).to_double())
  }
  Json::object(result)
}

///|
fn issue_json(issue : InspectionIssue, index : Int32) -> Json {
  let location : Map[String, Json] = {
    "line": Json::number(issue.line.to_double()),
    "section": Json::string(issue.section),
  }
  let evidence : Map[String, Json] = {
    "groupCode": json_opt_int(issue.group_code),
    "rawValue": json_opt_string(issue.raw_value),
  }
  let obj : Map[String, Json] = {
    "issue_index": Json::number(index.to_double()),
    "rule_id": Json::string(issue.rule_id),
    "severity": Json::string(issue.severity),
    "category": Json::string(issue.category),
    "message": Json::string(issue.message),
    "section": Json::string(issue.section),
    "line": Json::number(issue.line.to_double()),
    "entity_handle": json_opt_string(issue.entity_handle),
    "layer": json_opt_string(issue.layer),
    "suggestion": Json::string(issue.suggestion),
    "location": Json::object(location),
    "evidence": Json::object(evidence),
    "expected": Json::string(issue.expected),
    "actual": Json::string(issue.actual),
  }
  Json::object(obj)
}

///|
fn severity_counts(issues : Array[InspectionIssue]) -> Map[String, Int32] {
  let counts : Map[String, Int32] = { "error": 0, "warning": 0, "info": 0 }
  for issue in issues {
    counts[issue.severity] = counts.get_or_default(issue.severity, 0) + 1
  }
  counts
}

///|
pub fn report_json(report : DxfReport) -> String {
  let rows : Array[Json] = []
  for i, issue in report.issues {
    rows.push(issue_json(issue, i + 1))
  }
  let obj : Map[String, Json] = {
    "schema_version": Json::number(1.0),
    "source_name": Json::string(report.source_name),
    "entity_counts": json_counts(report.entity_counts),
    "block_entity_counts": json_counts(report.block_entity_counts),
    "issue_total": Json::number(report.issues.length().to_double()),
    "severity_counts": json_counts(severity_counts(report.issues)),
    "issues": Json::array(rows),
  }
  Json::object(obj).stringify(indent=2)
}

///|
fn safe_md(s : String) -> String {
  let b = StringBuilder()
  for ch in s {
    match ch {
      '&' => b.write_string("&amp;")
      '<' => b.write_string("&lt;")
      '>' => b.write_string("&gt;")
      '\r' | '\n' | '\t' => b.write_char(' ')
      '\\'
      | '`'
      | '*'
      | '_'
      | '['
      | ']'
      | '('
      | ')'
      | '#'
      | '!'
      | '|'
      | '~'
      | '{'
      | '}' => {
        b.write_char('\\')
        b.write_char(ch)
      }
      _ => if ch.to_int() >= 32 && ch.to_int() != 127 { b.write_char(ch) }
    }
  }
  b.to_string()
}

///|
fn optional_md(value : String?) -> String {
  match value {
    Some(s) => safe_md(s)
    None => "(none)"
  }
}

///|
pub fn report_markdown(report : DxfReport) -> String {
  let b = StringBuilder()
  let counts = severity_counts(report.issues)
  b.write_string(
    "# DXF Doctor report\n\nSource: \{safe_md(report.source_name)}\n\nIssues: \{report.issues.length()} | error: \{counts.get_or_default("error",0)} | warning: \{counts.get_or_default("warning",0)} | info: \{counts.get_or_default("info",0)}\n\n",
  )
  for
    entry in [
      ("Top-level entity records", report.entity_counts),
      ("Block-section entity records", report.block_entity_counts),
    ] {
    b.write_string("## \{entry.0}\n\n")
    let names = entry.1.keys().to_array()
    names.sort()
    for name in names {
      b.write_string("- \{safe_md(name)}: \{entry.1.get_or_default(name,0)}\n")
    }
    b.write_string("\n")
  }
  b.write_string("## Findings\n\n")
  for i, issue in report.issues {
    b.write_string(
      "### Issue \{i+1}: \{safe_md(issue.rule_id)} (\{safe_md(issue.severity)}, \{safe_md(issue.category)})\n\n",
    )
    b.write_string(
      "- Location: \{safe_md(issue.section)} line \{issue.line}; handle: \{optional_md(issue.entity_handle)}; layer: \{optional_md(issue.layer)}\n",
    )
    b.write_string("- Finding: \{safe_md(issue.message)}\n")
    let code = match issue.group_code {
      Some(n) => n.to_string()
      None => "(none)"
    }
    b.write_string(
      "- Evidence: group \{code}, raw: \{optional_md(issue.raw_value)}\n",
    )
    b.write_string(
      "- Expected: \{safe_md(issue.expected)}\n- Actual: \{safe_md(issue.actual)}\n- Suggestion: \{safe_md(issue.suggestion)}\n\n",
    )
  }
  b.write_string(
    "Read-only inspection. Findings are guidance, not an engineering or CAD conformance certificate.\n",
  )
  b.to_string()
}

///|
test "inherited parser diagnostics appear once in reports" {
  let r = inspect_dxf("odd.dxf", "0\nSECTION\n2", [])
  assert_eq(r.issues.length(), 4)
  let seen : Map[String, Bool] = Map([])
  for issue in r.issues {
    let key = "\{issue.rule_id}:\{issue.line}:\{issue.message}"
    assert_false(seen.get(key) is Some(true))
    seen[key] = true
  }
}

///|
test "top-level and block counts stay separate" {
  let r = inspect_dxf(
    "test.dxf",
    "0\nSECTION\n2\nBLOCKS\n0\nBLOCK\n2\nB\n0\nLINE\n0\nENDBLK\n0\nENDSEC\n0\nSECTION\n2\nENTITIES\n0\nLINE\n0\nINSERT\n0\nENDSEC\n0\nEOF\n",
    [],
  )
  assert_eq(r.issues.length(), 0)
  assert_eq(r.entity_counts.get("LINE"), Some(1))
  assert_eq(r.entity_counts.get("INSERT"), Some(1))
  assert_eq(r.block_entity_counts.get("LINE"), Some(1))
}

///|
test "safe JSON and Markdown from one issue array" {
  let r = inspect_dxf(
    "<script>\"test\".dxf",
    "0\nSECTION\n2\nENTITIES\n0\nLINE\n370\n<danger>\n0\nENDSEC\n0\nEOF\n",
    [],
  )
  assert_eq(r.issues.length(), 1)
  let j = report_json(r)
  let md = report_markdown(r)
  assert_true(j.contains("schema_version"))
  assert_true(j.contains("DXF-LW-001"))
  assert_true(md.contains("Issues: 1 | error: 1 | warning: 0 | info: 0"))
  assert_true(md.contains("&lt;script&gt;"))
  assert_false(md.contains("<script>"))
  assert_true(md.contains("&lt;danger&gt;"))
}

///|
test "native JSON roundtrip keeps evidence, order, counts and source string" {
  let r = inspect_dxf(
    "quote\"line\\.dxf",
    "0\nSECTION\n2\nENTITIES\n0\nLINE\n370\n37\n370\n25.5\n0\nENDSEC\n0\nEOF\n",
    [],
  )
  let decoded = @json.parse(report_json(r))
  match decoded {
    Json::Object(obj) => {
      assert_eq(obj.get("schema_version"), Some(Json::number(1.0)))
      assert_eq(obj.get("source_name"), Some(Json::string(r.source_name)))
      assert_eq(obj.get("issue_total"), Some(Json::number(2.0)))
      match obj.get("issues") {
        Some(Json::Array(rows)) => {
          assert_eq(rows.length(), 2)
          assert_eq(rows[0], issue_json(r.issues[0], 1))
          assert_eq(rows[1], issue_json(r.issues[1], 2))
        }
        _ => fail("issues must be a JSON array")
      }
    }
    _ => fail("report must be JSON object")
  }
  assert_true(
    report_markdown(r).contains("Issues: 2 | error: 1 | warning: 1 | info: 0"),
  )
}

///|
test "many diagnostics retain exact source section and unique line" {
  let b = StringBuilder()
  b.write_string("0\nSECTION\n2\nENTITIES\n")
  for i = 0; i < 1000; i = i + 1 {
    b.write_string("0\nLINE\n5\nA\n5\nB\n")
  }
  b.write_string("0\nENDSEC\n0\nEOF\n")
  let r = inspect_dxf("many.dxf", b.to_string(), [])
  assert_eq(r.issues.length(), 1000)
  for i, issue in r.issues {
    assert_eq(issue.section, "ENTITIES")
    assert_eq(issue.line, 9 + i * 6)
    assert_eq(issue.severity, "error")
  }
}