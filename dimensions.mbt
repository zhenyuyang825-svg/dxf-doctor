///|
#derive(Debug)
struct LinearDimensionSignature {
  entity : DxfEntity
  text_fields : Map[Int32, String]
  numeric_fields : Map[Int32, Double]
}

///|
fn dim_number(raw : String) -> Double? {
  try {
    let n = @string.parse_double(trim_ascii(raw))
    if n.is_finite() {
      Some(n)
    } else {
      None
    }
  } catch {
    _ => None
  }
}

///|
fn dim_is_numeric(code : Int32) -> Bool {
  (code >= 10 && code <= 59) || (code >= 210 && code <= 239)
}

///|
fn dimension_signature(entity : DxfEntity) -> LinearDimensionSignature? {
  // Do not merge records across block definitions: extractor does not track their identities.
  if entity.kind != "DIMENSION" || entity.in_block {
    return None
  }
  let text_fields : Map[Int32, String] = Map([])
  let numeric_fields : Map[Int32, Double] = Map([])
  let seen : Map[Int32, Bool] = Map([])
  for pair in entity.groups {
    let code = pair.code
    if code == 999 || code == 5 || code == 2 {
      continue
    }
    // XDATA, reactors and other overrides make equivalence ambiguous.
    if code >= 1000 || code == 102 {
      return None
    }
    if seen.get(code) is Some(true) {
      // Multiple subclass markers are legal, but carry no geometry. Other repeats are ambiguous.
      if code == 100 {
        continue
      } else {
        return None
      }
    }
    seen[code] = true
    if code == 100 {
      continue
    }
    if dim_is_numeric(code) {
      match dim_number(pair.value) {
        None => return None
        Some(n) => numeric_fields[code] = n
      }
    } else {
      let v = if code == 8 || code == 3 || code == 410 {
        normalize_keyword(pair.value)
      } else if code == 1 {
        pair.value
      } else {
        trim_ascii(pair.value)
      }
      text_fields[code] = v
    }
  }
  let mode = match text_fields.get(70) {
    Some(s) => parse_group_code(s)
    None => None
  }
  match mode {
    Some(t) => if t != 0 && t != 1 && t != 32 && t != 33 { return None }
    None => return None
  }
  // Only fully described linear/aligned dimensions. Measurement is optional in the format,
  // but this heuristic deliberately skips records without it or complete reference points.
  for code in [10, 20, 30, 11, 21, 31, 13, 23, 33, 14, 24, 34, 42] {
    if numeric_fields.get(code) is None {
      return None
    }
  }
  if mode is Some(0) || mode is Some(32) {
    if numeric_fields.get(50) is None {
      return None
    }
  }
  if text_fields.get(3) is None || text_fields.get(3) is Some("") {
    return None
  }
  if text_fields.get(8) is None || text_fields.get(8) is Some("") {
    return None
  }
  // Explicit/implicit model space is safe only when no contradictory layout marker exists.
  let space = match text_fields.get(67) {
    None => "0"
    Some(s) => s
  }
  if space != "0" && space != "1" {
    return None
  }
  text_fields[67] = space
  if space == "1" &&
    (text_fields.get(410) is None || text_fields.get(410) is Some("")) {
    return None
  }
  if space == "0" {
    match text_fields.get(410) {
      Some(layout) => if layout != "MODEL" { return None }
      None => text_fields[410] = "MODEL"
    }
  }
  // Do not infer rotation/OCS when partially specified. Only default or explicit complete vector.
  let ext_count = [210, 220, 230]
    .filter(fn(code) { numeric_fields.get(code) is Some(_) })
    .length()
  if ext_count == 0 {
    numeric_fields[210] = 0.0
    numeric_fields[220] = 0.0
    numeric_fields[230] = 1.0
  } else if ext_count != 3 {
    return None
  }
  Some({ entity, text_fields, numeric_fields, })
}

///|
fn dimension_match(
  a : LinearDimensionSignature,
  b : LinearDimensionSignature,
  tolerance : Double,
) -> Bool {
  if a.text_fields != b.text_fields {
    return false
  }
  if a.numeric_fields.keys().to_array().length() !=
    b.numeric_fields.keys().to_array().length() {
    return false
  }
  for entry in a.numeric_fields.iter() {
    match b.numeric_fields.get(entry.0) {
      None => return false
      Some(other) => if (entry.1 - other).abs() > tolerance { return false }
    }
  }
  true
}

///|
pub fn inspect_duplicate_dimensions(
  entities : DxfEntities,
  tolerance : Double,
) -> Array[InspectionIssue] {
  let results : Array[InspectionIssue] = []
  if !tolerance.is_finite() || tolerance <= 0.0 || !entities.issues.is_empty() {
    return results
  }
  let anchors : Array[LinearDimensionSignature] = []
  let mut checked = 0
  for entity in entities.entities {
    match dimension_signature(entity) {
      None => ()
      Some(sig) => {
        if checked >= 1000 {
          results.push({
            rule_id: "DXF-DIM-LIMIT",
            severity: "info",
            category: "P2",
            message: "Duplicate dimension inspection reached its 1000 eligible-record limit",
            section: "ENTITIES",
            line: entity.line,
            entity_handle: entity.handle,
            layer: entity.layer,
            group_code: None,
            raw_value: None,
            expected: "Bounded duplicate check",
            actual: "Remaining eligible records were not compared",
            suggestion: "Review larger drawings separately; no conclusion for skipped records.",
          })
          break
        }
        checked += 1
        let mut duplicate : LinearDimensionSignature? = None
        for anchor in anchors {
          if dimension_match(anchor, sig, tolerance) {
            duplicate = Some(anchor)
            break
          }
        }
        match duplicate {
          None => anchors.push(sig)
          Some(first) => {
            let prior = match first.entity.handle {
              Some(h) => h
              None => "(no handle)"
            }
            results.push({
              rule_id: "DXF-DIM-001",
              severity: "warning",
              category: "P2",
              message: "Potential duplicate linear/aligned dimension; prior record line \{first.entity.line}, handle \{prior}",
              section: "ENTITIES",
              line: entity.line,
              entity_handle: entity.handle,
              layer: entity.layer,
              group_code: None,
              raw_value: None,
              expected: "Distinct dimension geometry, style and metadata",
              actual: "Matched comparable record within absolute component tolerance \{tolerance}",
              suggestion: "Review both records manually; intentional redundant annotation is possible.",
            })
          }
        }
      }
    }
  }
  results
}

///|
fn dim_fixture(
  handle : String,
  x : String,
  y : String,
  space : String,
  layout : String,
  line : Int32,
) -> DxfEntity {
  let groups : Array[GroupPair] = []
  for
    item in [
      (5, handle),
      (8, "CUT"),
      (3, "STANDARD"),
      (70, "33"),
      (67, space),
      (410, layout),
      (10, "0"),
      (20, "0"),
      (30, "0"),
      (11, "1"),
      (21, "1"),
      (31, "0"),
      (13, "0"),
      (23, "0"),
      (33, "0"),
      (14, x),
      (24, y),
      (34, "0"),
      (42, "10"),
    ] {
    groups.push({ code: item.0, value: item.1, line, })
  }
  {
    kind: "DIMENSION",
    line,
    handle: Some(handle),
    layer: Some("CUT"),
    groups,
    in_block: false,
  }
}

///|
test "duplicate dimension exact and near tolerance, distinct geometry and layout" {
  let a = dim_fixture("A", "10", "0", "0", "Model", 1)
  let b = dim_fixture("B", "10.0000005", "0", "0", "Model", 20)
  let c = dim_fixture("C", "10.001", "0", "0", "Model", 40)
  let d = dim_fixture("D", "10", "0", "1", "Layout1", 60)
  let e = dim_fixture("E", "10", "0", "0", "Model", 80)
  let issues = inspect_duplicate_dimensions(
    { entities: [a, b, c, d, e], issues: [], },
    0.000001,
  )
  assert_eq(issues.length(), 2)
  assert_eq(issues[0].entity_handle, Some("B"))
  assert_eq(issues[1].entity_handle, Some("E"))
  assert_eq(issues[0].rule_id, "DXF-DIM-001")
}

///|
test "incomplete block and distinct annotation are skipped conservatively" {
  let a = dim_fixture("A", "10", "0", "0", "Model", 1)
  let b = dim_fixture("B", "10", "0", "0", "Model", 20)
  let c = dim_fixture("C", "10", "0", "0", "Model", 40)
  let d = dim_fixture("D", "10", "0", "0", "Model", 60)
  let incomplete = { ..b, groups: b.groups.filter(fn(p) { p.code != 42 }), }
  let block = { ..c, in_block: true, }
  d.groups.push({ code: 1, value: "MANUAL", line: 61, })
  let issues = inspect_duplicate_dimensions(
    { entities: [a, incomplete, block, d], issues: [], },
    0.000001,
  )
  assert_eq(issues.length(), 0)
}

///|
pub let default_dimension_tolerance : Double = 0.000001

///|
pub fn parse_positive_tolerance(raw : String) -> Double? {
  match dim_number(raw) {
    Some(n) => if n > 0.0 { Some(n) } else { None }
    None => None
  }
}

///|
test "parse positive finite tolerance" {
  assert_eq(parse_positive_tolerance("0.001"), Some(0.001))
  assert_eq(parse_positive_tolerance(" 1e-6 "), Some(0.000001))
  for raw in ["0", "-0.1", "NaN", "Infinity", "abc", "1e999", "1e-999", ""] {
    assert_eq(parse_positive_tolerance(raw), None)
  }
}

///|
test "custom tolerance changes only comparable dimensions" {
  let a = dim_fixture("A", "10", "0", "0", "Model", 1)
  let c = dim_fixture("C", "10.001", "0", "0", "Model", 40)
  let entities : DxfEntities = { entities: [a, c], issues: [], }
  assert_eq(
    inspect_duplicate_dimensions(entities, default_dimension_tolerance).length(),
    0,
  )
  assert_eq(inspect_duplicate_dimensions(entities, 0.002).length(), 1)
}

///|
#derive(Debug, Eq)
pub(all) struct DimensionExpectation {
  layer : String
  min_count : Int32
}

///|
pub fn parse_dimension_minimum(raw : String) -> Int32? {
  match parse_group_code(raw) {
    Some(n) => if n > 0 { Some(n) } else { None }
    None => None
  }
}

///|
// Counts explicit, top-level DIMENSION records only. No geometry inference.
pub fn inspect_dimension_expectations(
  sections : DxfSections,
  entities : DxfEntities,
  expectations : Array[DimensionExpectation],
) -> Array[InspectionIssue] {
  let issues : Array[InspectionIssue] = []
  if expectations.is_empty() ||
    !sections.issues.is_empty() ||
    !entities.issues.is_empty() {
    return issues
  }
  let mut origin : Int32? = None
  for sec in sections.sections {
    if normalize_keyword(sec.name) == "ENTITIES" {
      origin = Some(sec.line)
      break
    }
  }
  let line = match origin {
    Some(n) => n
    // No reliable location for an ENTITIES-based report.
    None => return issues
  }
  let counts : Map[String, Int32] = Map([])
  let mut unassigned = 0
  for entity in entities.entities {
    if entity.in_block || entity.kind != "DIMENSION" {
      continue
    }
    match entity.layer {
      None => unassigned += 1
      Some(name) => {
        let key = normalize_keyword(name)
        if key == "" {
          unassigned += 1
        } else {
          counts[key] = counts.get_or_default(key, 0) + 1
        }
      }
    }
  }
  // Repeat flags may give different minima for a layer: use the strongest once,
  // in first occurrence order.
  let minima : Map[String, Int32] = Map([])
  let order : Array[String] = []
  for e in expectations {
    let key = normalize_keyword(e.layer)
    if key == "" || e.min_count <= 0 {
      continue
    }
    match minima.get(key) {
      None => {
        minima[key] = e.min_count
        order.push(key)
      }
      Some(prior) => if e.min_count > prior { minima[key] = e.min_count }
    }
  }
  for key in order {
    let minimum = minima.get_or_default(key, 0)
    let observed = counts.get_or_default(key, 0)
    if observed < minimum {
      let uncertain = contains_non_ascii(key)
      issues.push({
        rule_id: "DXF-DIM-002",
        severity: if uncertain { "info" } else { "warning" },
        category: "P2",
        message: if uncertain {
          "Observed count below the configured minimum; Unicode layer-name case matching is incomplete"
        } else {
          "Fewer explicitly observed top-level DIMENSION records than the user-configured minimum"
        },
        section: "ENTITIES",
        line,
        entity_handle: None,
        layer: Some(key),
        group_code: None,
        raw_value: None,
        expected: "User-configured minimum \{minimum} top-level DIMENSION record(s) on layer \{key}",
        actual: "Observed \{observed} explicitly assigned record(s); \{unassigned} top-level DIMENSION record(s) have no explicit layer",
        suggestion: if uncertain {
          "Verify Unicode layer-name equivalence and the count in CAD; only exact non-ASCII characters and ASCII letter case were matched."
        } else {
          "Verify the configured expectation and drawing manually, including blocks and unassigned layers; this count does not prove any particular missing dimension."
        },
      })
    }
  }
  issues
}

///|
test "dimension count expectation uses explicit layer, excludes blocks, consolidates minimum" {
  let a = dim_fixture("A", "10", "0", "0", "Model", 1)
  let b = { ..a, layer: Some("cut"), handle: Some("B"), }
  let c = { ..a, layer: Some("OTHER"), handle: Some("C"), }
  let d = { ..a, layer: Some("CUT"), in_block: true, handle: Some("D"), }
  let e = { ..a, layer: None, handle: Some("E"), }
  let sections : DxfSections = {
    sections: [{ name: "ENTITIES", line: 1, groups: [], }],
    issues: [],
  }
  let entities : DxfEntities = { entities: [a, b, c, d, e], issues: [], }
  assert_eq(inspect_dimension_expectations(sections, entities, []).length(), 0)
  assert_eq(
    inspect_dimension_expectations(sections, entities, [
      { layer: "cut", min_count: 2, },
    ]).length(),
    0,
  )
  let issues = inspect_dimension_expectations(sections, entities, [
    { layer: "CUT", min_count: 3, },
    { layer: "cut", min_count: 4, },
    { layer: "OTHER", min_count: 1, },
  ])
  assert_eq(issues.length(), 1)
  assert_eq(issues[0].rule_id, "DXF-DIM-002")
  assert_eq(issues[0].layer, Some("CUT"))
  assert_eq(issues[0].line, 1)
  assert_eq(
    issues[0].actual,
    "Observed 2 explicitly assigned record(s); 1 top-level DIMENSION record(s) have no explicit layer",
  )
  assert_eq(
    issues[0].expected,
    "User-configured minimum 4 top-level DIMENSION record(s) on layer CUT",
  )
}

///|
test "dimension expectation minimum accepts positive integers only" {
  assert_eq(parse_dimension_minimum("2"), Some(2))
  assert_eq(parse_dimension_minimum("2147483647"), Some(2147483647))
  for value in ["0", "-1", "1.5", "2147483648", "NaN", ""] {
    assert_eq(parse_dimension_minimum(value), None)
  }
}
