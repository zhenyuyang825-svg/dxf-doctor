///|
#derive(Debug, Eq)
pub(all) struct InspectionIssue {
  rule_id : String
  severity : String
  category : String
  message : String
  section : String
  line : Int32
  entity_handle : String?
  layer : String?
  group_code : Int32?
  raw_value : String?
  expected : String
  actual : String
  suggestion : String
}

///|
fn is_valid_lineweight(value : Int32) -> Bool {
  match value {
    -3
    | -2
    | -1
    | 0
    | 5
    | 9
    | 13
    | 15
    | 18
    | 20
    | 25
    | 30
    | 35
    | 40
    | 50
    | 53
    | 60
    | 70
    | 80
    | 90
    | 100
    | 106
    | 120
    | 140
    | 158
    | 200
    | 211 => true
    _ => false
  }
}

///|
fn contains_pipe(value : String) -> Bool {
  for ch in value {
    if ch == '|' {
      return true
    }
  }
  false
}

///|
fn find_group_pair(groups : Array[GroupPair], code : Int32) -> GroupPair? {
  for pair in groups {
    if pair.code == code {
      return Some(pair)
    }
  }
  None
}

///|
fn check_lineweight_groups(
  groups : Array[GroupPair],
  section : String,
  entity_handle : String?,
  layer : String?,
  issues : Array[InspectionIssue],
) -> Unit {
  for pair in groups {
    if pair.code != 370 {
      continue
    }
    match parse_group_code(pair.value) {
      None =>
        issues.push({
          rule_id: "DXF-LW-001",
          severity: "error",
          category: "P1",
          message: "Invalid numeric value for lineweight group 370",
          section,
          line: pair.line,
          entity_handle,
          layer,
          group_code: Some(370),
          raw_value: Some(pair.value),
          expected: "Integer AcDb::LineWeight enum (-3,-2,-1,0,5,9,13,15,18,20,25,30,35,40,50,53,60,70,80,90,100,106,120,140,158,200,211)",
          actual: pair.value,
          suggestion: "Replace group 370 with a valid integer AcDb::LineWeight enum value; do not auto-correct.",
        })
      Some(lw) =>
        if !is_valid_lineweight(lw) {
          issues.push({
            rule_id: "DXF-LW-002",
            severity: "warning",
            category: "P2",
            message: "Lineweight group 370 integer is outside Autodesk AcDb::LineWeight valid set",
            section,
            line: pair.line,
            entity_handle,
            layer,
            group_code: Some(370),
            raw_value: Some(pair.value),
            expected: "Valid AcDb::LineWeight enum (-3,-2,-1,0,5,9,13,15,18,20,25,30,35,40,50,53,60,70,80,90,100,106,120,140,158,200,211)",
            actual: pair.value,
            suggestion: "Review group 370 and select a standard AcDb::LineWeight enum value; do not auto-correct.",
          })
        }
    }
  }
}

///|
fn is_layer_flag_exempt(groups : Array[GroupPair]) -> Bool {
  for pair in groups {
    if pair.code == 70 {
      match parse_group_code(pair.value) {
        // Ambiguous flag value: conservatively exempt.
        None => return true
        Some(flags) =>
          // Frozen (1), new-viewport frozen (2), locked (4), xref-dependent (16), xref-resolved (32), referenced (64).
          if (flags & (1 | 2 | 4 | 16 | 32 | 64)) != 0 {
            return true
          }
      }
    }
  }
  false
}

///|
fn collect_referenced_layers(
  sections : DxfSections,
  entities : DxfEntities,
) -> Map[String, Bool] {
  let used : Map[String, Bool] = Map([])
  for entity in entities.entities {
    match entity.layer {
      Some(name) => {
        let key = normalize_keyword(name)
        if key != "" {
          used[key] = true
        }
      }
      None => ()
    }
    for pair in entity.groups {
      if pair.code == 8 || pair.code == 1003 {
        let key = normalize_keyword(pair.value)
        if key != "" {
          used[key] = true
        }
      }
    }
  }
  for sec in sections.sections {
    // XDATA layer declarations may occur outside drawable records as well.
    for pair in sec.groups {
      if pair.code == 1003 {
        let key = normalize_keyword(pair.value)
        if key != "" {
          used[key] = true
        }
      }
    }
    let sec_name = normalize_keyword(sec.name)
    if sec_name == "BLOCKS" || sec_name == "ENTITIES" {
      for pair in sec.groups {
        if pair.code == 8 || pair.code == 1003 {
          let key = normalize_keyword(pair.value)
          if key != "" {
            used[key] = true
          }
        }
      }
    } else if sec_name == "HEADER" {
      let mut in_clayer = false
      for pair in sec.groups {
        if pair.code == 9 {
          in_clayer = normalize_keyword(pair.value) == "$CLAYER"
        } else if pair.code == 0 {
          in_clayer = false
        } else if in_clayer && pair.code == 8 {
          let key = normalize_keyword(pair.value)
          if key != "" {
            used[key] = true
          }
          in_clayer = false
        }
      }
    }
  }
  used
}

///|
fn has_entities_section(sections : DxfSections) -> Bool {
  for sec in sections.sections {
    if normalize_keyword(sec.name) == "ENTITIES" {
      return true
    }
  }
  false
}

///|
pub fn inspect_records(
  sections : DxfSections,
  entities : DxfEntities,
  layers : DxfLayers,
  layer_allowlist : Array[String],
) -> Array[InspectionIssue] {
  let issues : Array[InspectionIssue] = []

  // A) Lineweight (group 370) in all entities and declared layers.
  for entity in entities.entities {
    let section = if entity.in_block { "BLOCKS" } else { "ENTITIES" }
    check_lineweight_groups(
      entity.groups,
      section,
      entity.handle,
      entity.layer,
      issues,
    )
  }
  for layer in layers.layers {
    check_lineweight_groups(
      layer.groups,
      "TABLES",
      layer.handle,
      layer.name,
      issues,
    )
  }

  // B) Case-insensitive declared duplicate layer names.
  let seen_layers : Map[String, Int32] = Map([])
  let ambiguous_layers : Map[String, Bool] = Map([])
  for layer in layers.layers {
    match layer.name {
      None => ()
      Some(raw_name) => {
        let key = normalize_keyword(raw_name)
        if key == "" {
          continue
        }
        let name_pair = find_group_pair(layer.groups, 2)
        let pair_line = match name_pair {
          Some(p) => p.line
          None => layer.line
        }
        let pair_raw = match name_pair {
          Some(p) => p.value
          None => raw_name
        }
        match seen_layers.get(key) {
          None => seen_layers[key] = pair_line
          Some(first_line) => {
            ambiguous_layers[key] = true
            issues.push({
              rule_id: "DXF-LAYER-001",
              severity: "warning",
              category: "P2",
              message: "Duplicate declared layer name (case-insensitive); first declared at line \{first_line}",
              section: "TABLES",
              line: pair_line,
              entity_handle: layer.handle,
              layer: Some(raw_name),
              group_code: Some(2),
              raw_value: Some(pair_raw),
              expected: "Unique case-insensitive layer name in TABLES/LAYER",
              actual: pair_raw,
              suggestion: "Review duplicate LAYER records and reconcile their properties manually.",
            })
          }
        }
      }
    }
  }

  // C) Candidate unused ordinary declared layers (strictly gated on clean parse and ENTITIES presence).
  let can_check_unused = sections.issues.is_empty() &&
    entities.issues.is_empty() &&
    layers.issues.is_empty() &&
    has_entities_section(sections)
  if can_check_unused {
    let used_layers = collect_referenced_layers(sections, entities)
    let allowlist : Map[String, Bool] = Map([])
    for entry in layer_allowlist {
      let key = normalize_keyword(entry)
      if key != "" {
        allowlist[key] = true
      }
    }
    let reported_unused : Map[String, Bool] = Map([])
    for layer in layers.layers {
      match layer.name {
        None => ()
        Some(raw_name) => {
          let key = normalize_keyword(raw_name)
          if key == "" || key == "0" || key == "DEFPOINTS" ||
            contains_non_ascii(raw_name) {
            continue
          }
          if contains_pipe(raw_name) {
            continue
          }
          if ambiguous_layers.get(key) is Some(true) {
            continue
          }
          if allowlist.get(key) is Some(true) {
            continue
          }
          if used_layers.get(key) is Some(true) {
            continue
          }
          if is_layer_flag_exempt(layer.groups) {
            continue
          }
          if reported_unused.get(key) is Some(true) {
            continue
          }
          reported_unused[key] = true
          let name_pair = find_group_pair(layer.groups, 2)
          let pair_line = match name_pair {
            Some(p) => p.line
            None => layer.line
          }
          let pair_raw = match name_pair {
            Some(p) => p.value
            None => raw_name
          }
          issues.push({
            rule_id: "DXF-LAYER-002",
            severity: "info",
            category: "P2",
            message: "Candidate unused ordinary layer with no observed references",
            section: "TABLES",
            line: pair_line,
            entity_handle: layer.handle,
            layer: Some(raw_name),
            group_code: Some(2),
            raw_value: Some(pair_raw),
            expected: "Layer referenced by entities, blocks, XDATA (1003), or $CLAYER",
            actual: pair_raw,
            suggestion: "Verify whether this layer is kept for templates, scripts, or external workflows.",
          })
        }
      }
    }
  }
  issues
}

///|
test "lineweight valid and invalid group 370 with exact raw line evidence" {
  let sections : DxfSections = {
    sections: [{ name: "ENTITIES", line: 1, groups: [], }],
    issues: [],
  }
  let entities : DxfEntities = {
    entities: [
      {
        kind: "LINE",
        line: 10,
        handle: Some("E1"),
        layer: Some("0"),
        groups: [
          { code: 370, value: "25", line: 12, },
          { code: 371, value: "999", line: 14, },
        ],
        in_block: false,
      },
      {
        kind: "CIRCLE",
        line: 20,
        handle: Some("E2"),
        layer: Some("0"),
        groups: [{ code: 370, value: "-4", line: 24, }],
        in_block: false,
      },
      {
        kind: "ARC",
        line: 30,
        handle: Some("B1"),
        layer: Some("0"),
        groups: [{ code: 370, value: "25.5", line: 36, }],
        in_block: true,
      },
    ],
    issues: [],
  }
  let layers : DxfLayers = {
    layers: [
      {
        name: Some("0"),
        line: 40,
        handle: Some("L0"),
        groups: [
          { code: 2, value: "0", line: 42, },
          { code: 370, value: "37", line: 46, },
        ],
      },
      {
        name: Some("Defpoints"),
        line: 50,
        handle: Some("L1"),
        groups: [{ code: 2, value: "Defpoints", line: 52, }],
      },
    ],
    issues: [],
  }
  let issues = inspect_records(sections, entities, layers, [])
  assert_eq(issues.length(), 3)

  assert_eq(issues[0].rule_id, "DXF-LW-002")
  assert_eq(issues[0].severity, "warning")
  assert_eq(issues[0].category, "P2")
  assert_eq(issues[0].section, "ENTITIES")
  assert_eq(issues[0].line, 24)
  assert_eq(issues[0].entity_handle, Some("E2"))
  assert_eq(issues[0].group_code, Some(370))
  assert_eq(issues[0].raw_value, Some("-4"))

  assert_eq(issues[1].rule_id, "DXF-LW-001")
  assert_eq(issues[1].severity, "error")
  assert_eq(issues[1].category, "P1")
  assert_eq(issues[1].section, "BLOCKS")
  assert_eq(issues[1].line, 36)
  assert_eq(issues[1].entity_handle, Some("B1"))
  assert_eq(issues[1].group_code, Some(370))
  assert_eq(issues[1].raw_value, Some("25.5"))

  assert_eq(issues[2].rule_id, "DXF-LW-002")
  assert_eq(issues[2].severity, "warning")
  assert_eq(issues[2].category, "P2")
  assert_eq(issues[2].section, "TABLES")
  assert_eq(issues[2].line, 46)
  assert_eq(issues[2].entity_handle, Some("L0"))
  assert_eq(issues[2].layer, Some("0"))
  assert_eq(issues[2].group_code, Some(370))
  assert_eq(issues[2].raw_value, Some("37"))
}

///|
test "duplicate layer names case-insensitive" {
  let sections : DxfSections = {
    sections: [
      {
        name: "ENTITIES",
        line: 1,
        groups: [{ code: 8, value: "Wall", line: 4, }],
      },
    ],
    issues: [],
  }
  let entities : DxfEntities = { entities: [], issues: [], }
  let layers : DxfLayers = {
    layers: [
      {
        name: Some("Wall"),
        line: 10,
        handle: Some("L1"),
        groups: [{ code: 2, value: "Wall", line: 12, }],
      },
      {
        name: Some("wall"),
        line: 20,
        handle: Some("L2"),
        groups: [{ code: 2, value: "wall", line: 22, }],
      },
    ],
    issues: [],
  }
  let issues = inspect_records(sections, entities, layers, [])
  assert_eq(issues.length(), 1)
  assert_eq(issues[0].rule_id, "DXF-LAYER-001")
  assert_eq(issues[0].severity, "warning")
  assert_eq(issues[0].category, "P2")
  assert_eq(issues[0].section, "TABLES")
  assert_eq(issues[0].line, 22)
  assert_eq(issues[0].entity_handle, Some("L2"))
  assert_eq(issues[0].layer, Some("wall"))
  assert_eq(issues[0].group_code, Some(2))
  assert_eq(issues[0].raw_value, Some("wall"))
}

///|
test "unused layer conservative exemptions and candidate info" {
  let sections : DxfSections = {
    sections: [
      {
        name: "HEADER",
        line: 1,
        groups: [
          { code: 9, value: "$CLAYER", line: 2, },
          { code: 8, value: "CurrentLayer", line: 4, },
        ],
      },
      {
        name: "BLOCKS",
        line: 10,
        groups: [{ code: 1003, value: "XdataLayer", line: 14, }],
      },
      {
        name: "ENTITIES",
        line: 20,
        groups: [{ code: 8, value: "UsedInSection", line: 24, }],
      },
    ],
    issues: [],
  }
  let entities : DxfEntities = {
    entities: [
      {
        kind: "LINE",
        line: 30,
        handle: Some("E1"),
        layer: Some("UsedInBlock"),
        groups: [],
        in_block: true,
      },
    ],
    issues: [],
  }
  let layers : DxfLayers = {
    layers: [
      {
        name: Some("0"),
        line: 40,
        handle: Some("L0"),
        groups: [{ code: 2, value: "0", line: 42, }],
      },
      {
        name: Some("Defpoints"),
        line: 50,
        handle: Some("L1"),
        groups: [{ code: 2, value: "Defpoints", line: 52, }],
      },
      {
        name: Some("CurrentLayer"),
        line: 60,
        handle: Some("L2"),
        groups: [{ code: 2, value: "CurrentLayer", line: 62, }],
      },
      {
        name: Some("XdataLayer"),
        line: 70,
        handle: Some("L3"),
        groups: [{ code: 2, value: "XdataLayer", line: 72, }],
      },
      {
        name: Some("UsedInSection"),
        line: 80,
        handle: Some("L4"),
        groups: [{ code: 2, value: "UsedInSection", line: 82, }],
      },
      {
        name: Some("UsedInBlock"),
        line: 90,
        handle: Some("L5"),
        groups: [{ code: 2, value: "UsedInBlock", line: 92, }],
      },
      {
        name: Some("AllowedLayer"),
        line: 100,
        handle: Some("L6"),
        groups: [{ code: 2, value: "AllowedLayer", line: 102, }],
      },
      {
        name: Some("XREF|PIPE"),
        line: 110,
        handle: Some("L7"),
        groups: [{ code: 2, value: "XREF|PIPE", line: 112, }],
      },
      {
        name: Some("LockedLayer"),
        line: 120,
        handle: Some("L8"),
        groups: [
          { code: 2, value: "LockedLayer", line: 122, },
          { code: 70, value: "4", line: 124, },
        ],
      },
      {
        name: Some("FlagRefLayer"),
        line: 130,
        handle: Some("L9"),
        groups: [
          { code: 2, value: "FlagRefLayer", line: 132, },
          { code: 70, value: "64", line: 134, },
        ],
      },
      {
        name: Some("UnusedOrdinary"),
        line: 140,
        handle: Some("L10"),
        groups: [
          { code: 2, value: "UnusedOrdinary", line: 142, },
          { code: 70, value: "0", line: 144, },
        ],
      },
    ],
    issues: [],
  }
  let issues = inspect_records(sections, entities, layers, ["allowedlayer"])
  assert_eq(issues.length(), 1)
  assert_eq(issues[0].rule_id, "DXF-LAYER-002")
  assert_eq(issues[0].severity, "info")
  assert_eq(issues[0].category, "P2")
  assert_eq(issues[0].section, "TABLES")
  assert_eq(issues[0].line, 142)
  assert_eq(issues[0].entity_handle, Some("L10"))
  assert_eq(issues[0].layer, Some("UnusedOrdinary"))
  assert_eq(issues[0].group_code, Some(2))
  assert_eq(issues[0].raw_value, Some("UnusedOrdinary"))
}

///|
test "malformed input suppresses unused layer candidates" {
  let sections : DxfSections = {
    sections: [{ name: "ENTITIES", line: 1, groups: [], }],
    issues: [{ code: "PARSE-001", line: 5, message: "Malformed group", }],
  }
  let entities : DxfEntities = { entities: [], issues: [], }
  let layers : DxfLayers = {
    layers: [
      {
        name: Some("UnusedOrdinary"),
        line: 10,
        handle: Some("L1"),
        groups: [{ code: 2, value: "UnusedOrdinary", line: 12, }],
      },
    ],
    issues: [],
  }
  let issues = inspect_records(sections, entities, layers, [])
  assert_eq(issues.length(), 0)
}

///|
test "the complete documented lineweight enum is accepted" {
  for
    value in [
      -3, -2, -1, 0, 5, 9, 13, 15, 18, 20, 25, 30, 35, 40, 50, 53, 60, 70, 80, 90,
      100, 106, 120, 140, 158, 200, 211,
    ] {
    assert_true(is_valid_lineweight(value))
  }
  for value in [-4, 1, 37, 212, 999] {
    assert_false(is_valid_lineweight(value))
  }
}

///|
test "duplicate ambiguous layer is not separately reported as unused" {
  let sec = parse_sections(
    tokenize_dxf(
      "0\nSECTION\n2\nTABLES\n0\nTABLE\n2\nLAYER\n0\nLAYER\n2\nA\n0\nLAYER\n2\na\n70\n64\n0\nENDTAB\n0\nENDSEC\n0\nSECTION\n2\nENTITIES\n0\nENDSEC\n0\nEOF\n",
    ),
  )
  let issues = inspect_records(sec, parse_entities(sec), parse_layers(sec), [])
  assert_eq(issues.length(), 1)
  assert_eq(issues[0].rule_id, "DXF-LAYER-001")
}

///|
test "XDATA reference outside drawable sections is conservatively counted" {
  let sec = parse_sections(
    tokenize_dxf(
      "0\nSECTION\n2\nTABLES\n0\nTABLE\n2\nLAYER\n0\nLAYER\n2\nA\n0\nENDTAB\n0\nENDSEC\n0\nSECTION\n2\nOBJECTS\n0\nDICTIONARY\n1003\nA\n0\nENDSEC\n0\nSECTION\n2\nENTITIES\n0\nENDSEC\n0\nEOF\n",
    ),
  )
  assert_eq(
    inspect_records(sec, parse_entities(sec), parse_layers(sec), []).length(),
    0,
  )
}

///|
test "synthetic example reports only unreferenced ordinary layer" {
  let sec = parse_sections(
    tokenize_dxf(
      "0\nSECTION\n2\nHEADER\n9\n$ACADVER\n1\nAC1015\n0\nENDSEC\n0\nSECTION\n2\nTABLES\n0\nTABLE\n2\nLAYER\n70\n3\n0\nLAYER\n5\n10\n2\n0\n70\n0\n62\n7\n6\nCONTINUOUS\n370\n-3\n0\nLAYER\n5\n11\n2\nCUT\n70\n0\n62\n1\n6\nCONTINUOUS\n370\n25\n0\nLAYER\n5\n12\n2\nNOT_USED\n70\n0\n62\n2\n6\nCONTINUOUS\n370\n-3\n0\nENDTAB\n0\nENDSEC\n0\nSECTION\n2\nBLOCKS\n0\nENDSEC\n0\nSECTION\n2\nENTITIES\n0\nLINE\n5\n20\n8\nCUT\n10\n0\n20\n0\n30\n0\n11\n100\n21\n0\n31\n0\n370\n-1\n0\nCIRCLE\n5\n21\n8\n0\n10\n50\n20\n50\n30\n0\n40\n10\n370\n-1\n0\nENDSEC\n0\nEOF\n",
    ),
  )
  let res = inspect_records(sec, parse_entities(sec), parse_layers(sec), [])
  assert_eq(res.length(), 1)
  assert_eq(res[0].rule_id, "DXF-LAYER-002")
  assert_eq(res[0].layer, Some("NOT_USED"))
  assert_eq(res[0].severity, "info")
}

///|
// Opt-in naming convention: no assumptions about drawing standards when omitted.
pub fn inspect_layer_prefixes(
  layers : DxfLayers,
  allowed_prefixes : Array[String],
  layer_allowlist : Array[String],
) -> Array[InspectionIssue] {
  let issues : Array[InspectionIssue] = []
  let prefixes : Array[String] = []
  let mut unicode_prefix = false
  for prefix in allowed_prefixes {
    if contains_non_ascii(prefix) {
      unicode_prefix = true
    }
    let name = normalize_keyword(prefix)
    if name != "" {
      prefixes.push(name)
    }
  }
  if prefixes.is_empty() || !layers.issues.is_empty() {
    return issues
  }
  let exemptions : Map[String, Bool] = Map([])
  for exemption in layer_allowlist {
    exemptions[normalize_keyword(exemption)] = true
  }
  let expected_list = prefixes.join(", ")
  for layer in layers.layers {
    match layer.name {
      None => ()
      Some(raw_name) => {
        let key = normalize_keyword(raw_name)
        if key == "" ||
          key == "0" ||
          key == "DEFPOINTS" ||
          contains_pipe(raw_name) ||
          exemptions.get(key) is Some(true) {
          continue
        }
        // Externally dependent and ambiguous records can be outside local naming policy.
        let mut xref = false
        for pair in layer.groups {
          if pair.code == 70 {
            match parse_group_code(pair.value) {
              None => xref = true
              Some(flags) => if (flags & (16 | 32)) != 0 { xref = true }
            }
          }
        }
        if xref {
          continue
        }
        let mut matched = false
        for prefix in prefixes {
          if key.has_prefix(prefix) {
            matched = true
            break
          }
        }
        if !matched && !unicode_prefix && !contains_non_ascii(raw_name) {
          let name_pair = find_group_pair(layer.groups, 2)
          let pair_line = match name_pair {
            Some(p) => p.line
            None => layer.line
          }
          let pair_raw = match name_pair {
            Some(p) => p.value
            None => raw_name
          }
          issues.push({
            rule_id: "DXF-LAYER-003",
            severity: "warning",
            category: "P2",
            message: "Declared layer name does not match any configured --layer-prefix",
            section: "TABLES",
            line: pair_line,
            entity_handle: layer.handle,
            layer: Some(raw_name),
            group_code: Some(2),
            raw_value: Some(pair_raw),
            expected: "Layer name starting with one of: \{expected_list} (case-insensitive)",
            actual: pair_raw,
            suggestion: "Review the naming convention; rename manually or exempt with --allow-layer.",
          })
        }
      }
    }
  }
  issues
}

///|
test "opt-in layer prefixes preserve reserved, allowed, external and matched layers" {
  let names = [
    "0", "Defpoints", "XREF|WALL", "a-wall", "S-BEAM", "EXEMPT_ME", "BAD_LAYER",
    "EXTERNAL",
  ]
  let records : Array[DxfLayer] = []
  for i, name in names {
    records.push({
      name: Some(name),
      line: i * 10 + 1,
      handle: Some("L\{i}"),
      groups: [
        { code: 2, value: name, line: i * 10 + 3, },
        {
          code: 70,
          value: if name == "EXTERNAL" {
            "16"
          } else {
            "0"
          },
          line: i * 10 + 5,
        },
      ],
    })
  }
  let layers : DxfLayers = { layers: records, issues: [], }
  assert_eq(inspect_layer_prefixes(layers, [], []).length(), 0)
  let issues = inspect_layer_prefixes(layers, ["A-", "s-"], ["exempt_me"])
  assert_eq(issues.length(), 1)
  assert_eq(issues[0].rule_id, "DXF-LAYER-003")
  assert_eq(issues[0].severity, "warning")
  assert_eq(issues[0].line, 63)
  assert_eq(issues[0].entity_handle, Some("L6"))
  assert_eq(issues[0].raw_value, Some("BAD_LAYER"))
}
