///|
#derive(Debug, Eq)
pub(all) struct DxfEntity {
  kind : String
  line : Int32
  handle : String?
  layer : String?
  groups : Array[GroupPair]
  in_block : Bool
}

///|
#derive(Debug, Eq)
pub(all) struct DxfEntities {
  entities : Array[DxfEntity]
  issues : Array[ParseIssue]
}

///|
fn flush_entity(
  entities : Array[DxfEntity],
  kind : String?,
  line : Int32,
  handle : String?,
  layer : String?,
  groups : Array[GroupPair],
  in_block : Bool,
) -> Unit {
  match kind {
    Some(k) =>
      entities.push({ kind: k, line, handle, layer, groups, in_block, })
    None => ()
  }
}

///|
pub fn parse_entities(input : DxfSections) -> DxfEntities {
  let entities : Array[DxfEntity] = []
  let issues : Array[ParseIssue] = []
  for issue in input.issues {
    issues.push(issue)
  }

  for section in input.sections {
    let section_name = normalize_keyword(section.name)
    if section_name != "ENTITIES" && section_name != "BLOCKS" {
      continue
    }
    let is_blocks = section_name == "BLOCKS"
    let mut in_block = false
    let mut block_start_line = section.line
    let mut seen_record = false

    let mut active_kind : String? = None
    let mut active_line = 0
    let mut active_handle : String? = None
    let mut active_layer : String? = None
    let mut seen_handle = false
    let mut seen_layer = false
    let mut active_groups : Array[GroupPair] = []
    let mut active_in_block = false

    for group in section.groups {
      if group.code == 0 {
        flush_entity(
          entities, active_kind, active_line, active_handle, active_layer, active_groups,
          active_in_block,
        )
        active_kind = None
        active_line = 0
        active_handle = None
        active_layer = None
        seen_handle = false
        seen_layer = false
        active_groups = []
        active_in_block = false
        seen_record = true

        let kind = normalize_keyword(group.value)
        if is_blocks && kind == "BLOCK" {
          if in_block {
            issues.push({
              code: "NESTED_BLOCK",
              line: group.line,
              message: "Nested BLOCK encountered before ENDBLK",
            })
          }
          in_block = true
          block_start_line = group.line
        } else if is_blocks && kind == "ENDBLK" {
          if !in_block {
            issues.push({
              code: "STRAY_ENDBLK",
              line: group.line,
              message: "ENDBLK encountered without matching BLOCK",
            })
          } else {
            in_block = false
          }
        } else {
          if kind == "" {
            issues.push({
              code: "EMPTY_ENTITY_KIND",
              line: group.line,
              message: "Blank group 0 entity kind",
            })
          }
          if is_blocks && !in_block {
            issues.push({
              code: "RECORD_OUTSIDE_BLOCK",
              line: group.line,
              message: "Record in BLOCKS outside a BLOCK/ENDBLK pair",
            })
          }
          active_kind = Some(kind)
          active_line = group.line
          active_in_block = is_blocks
        }
      } else if !seen_record {
        if group.code != 999 {
          issues.push({
            code: "STRAY_GROUP",
            line: group.line,
            message: "Stray group code \{group.code} before first record in \{section_name}",
          })
        }
      } else {
        match active_kind {
          Some(_) => {
            active_groups.push(group)
            if group.code == 5 {
              let trimmed = trim_ascii(group.value)
              if seen_handle {
                issues.push({
                  code: "DUPLICATE_HANDLE",
                  line: group.line,
                  message: "Duplicate handle in entity record",
                })
              } else {
                seen_handle = true
                if trimmed.length() > 0 {
                  active_handle = Some(trimmed)
                }
              }
            } else if group.code == 8 {
              let trimmed = trim_ascii(group.value)
              if seen_layer {
                issues.push({
                  code: "DUPLICATE_LAYER",
                  line: group.line,
                  message: "Duplicate layer in entity record",
                })
              } else {
                seen_layer = true
                if trimmed.length() > 0 {
                  active_layer = Some(trimmed)
                }
              }
            }
          }
          None => ()
        }
      }
    }

    flush_entity(
      entities, active_kind, active_line, active_handle, active_layer, active_groups,
      active_in_block,
    )
    if is_blocks && in_block {
      issues.push({
        code: "MISSING_ENDBLK",
        line: block_start_line,
        message: "Missing ENDBLK before end of BLOCKS section",
      })
    }
  }

  { entities, issues, }
}

///|
test "parse_entities extracts LINE and CIRCLE with metadata and raw groups" {
  let dxf = "0\nSECTION\n2\nENTITIES\n0\nLINE\n5\n  1A  \n8\n  WALLS \n10\n0.0\n0\ncircle\n5\n2B\n8\n0\n40\n5.0\n0\nENDSEC\n0\nEOF"
  let parsed = parse_entities(parse_sections(tokenize_dxf(dxf)))
  assert_eq(parsed.issues.length(), 0)
  assert_eq(parsed.entities.length(), 2)
  assert_eq(parsed.entities[0].kind, "LINE")
  assert_eq(parsed.entities[0].handle, Some("1A"))
  assert_eq(parsed.entities[0].layer, Some("WALLS"))
  assert_eq(parsed.entities[0].in_block, false)
  assert_eq(parsed.entities[0].groups.length(), 3)
  assert_eq(parsed.entities[0].groups[0].value, "  1A  ")
  assert_eq(parsed.entities[1].kind, "CIRCLE")
  assert_eq(parsed.entities[1].handle, Some("2B"))
  assert_eq(parsed.entities[1].layer, Some("0"))
  assert_eq(parsed.entities[1].groups.length(), 3)
}

///|
test "parse_entities preserves unknown entity kind as canonical keyword" {
  let dxf = "0\nSECTION\n2\nENTITIES\n0\n  my_custom_entity  \n8\nCUSTOM\n0\nENDSEC\n0\nEOF"
  let parsed = parse_entities(parse_sections(tokenize_dxf(dxf)))
  assert_eq(parsed.issues.length(), 0)
  assert_eq(parsed.entities.length(), 1)
  assert_eq(parsed.entities[0].kind, "MY_CUSTOM_ENTITY")
  assert_eq(parsed.entities[0].layer, Some("CUSTOM"))
}

///|
test "parse_entities handles optional and duplicate handle and layer" {
  let dxf =
    #|0
    #|SECTION
    #|2
    #|ENTITIES
    #|0
    #|POINT
    #|10
    #|1.0
    #|0
    #|LINE
    #|5
    #|H1
    #|5
    #|H2
    #|8
    #|L1
    #|8
    #|L2
    #|0
    #|ENDSEC
    #|0
    #|EOF
  let parsed = parse_entities(parse_sections(tokenize_dxf(dxf)))
  assert_eq(parsed.entities.length(), 2)
  assert_eq(parsed.entities[0].handle, None)
  assert_eq(parsed.entities[0].layer, None)
  assert_eq(parsed.entities[1].handle, Some("H1"))
  assert_eq(parsed.entities[1].layer, Some("L1"))
  assert_eq(parsed.issues.length(), 2)
  assert_eq(parsed.issues[0].code, "DUPLICATE_HANDLE")
  assert_eq(parsed.issues[1].code, "DUPLICATE_LAYER")
}

///|
test "parse_entities handles BLOCKS and block structure diagnostics" {
  let dxf =
    #|0
    #|SECTION
    #|2
    #|BLOCKS
    #|0
    #|ENDBLK
    #|0
    #|BLOCK
    #|2
    #|B1
    #|0
    #|LINE
    #|8
    #|0
    #|0
    #|BLOCK
    #|2
    #|B2
    #|0
    #|CIRCLE
    #|40
    #|2.0
    #|0
    #|ENDSEC
    #|0
    #|EOF
  let parsed = parse_entities(parse_sections(tokenize_dxf(dxf)))
  assert_eq(parsed.entities.length(), 2)
  assert_eq(parsed.entities[0].kind, "LINE")
  assert_eq(parsed.entities[0].in_block, true)
  assert_eq(parsed.entities[1].kind, "CIRCLE")
  assert_eq(parsed.entities[1].in_block, true)
  assert_eq(parsed.issues.length(), 3)
  assert_eq(parsed.issues[0].code, "STRAY_ENDBLK")
  assert_eq(parsed.issues[1].code, "NESTED_BLOCK")
  assert_eq(parsed.issues[2].code, "MISSING_ENDBLK")
}

///|
test "parse_entities ignores 999 comments, diagnoses stray groups, and does not mutate input" {
  let input : DxfSections = {
    sections: [
      {
        name: "ENTITIES",
        line: 1,
        groups: [
          { code: 999, value: "leading comment", line: 2, },
          { code: 10, value: "99.0", line: 4, },
          { code: 0, value: "POINT", line: 6, },
        ],
      },
    ],
    issues: [{ code: "upstream", line: 1, message: "prior issue", }],
  }
  let parsed = parse_entities(input)
  assert_eq(input.issues.length(), 1)
  assert_eq(parsed.entities.length(), 1)
  assert_eq(parsed.entities[0].kind, "POINT")
  assert_eq(parsed.issues.length(), 2)
  assert_eq(parsed.issues[0].code, "upstream")
  assert_eq(parsed.issues[1].code, "STRAY_GROUP")
}

///|
test "empty first metadata is not overwritten by repeated groups, and orphan block record diagnosed" {
  let input = tokenize_dxf(
    "0\nSECTION\n2\nBLOCKS\n0\nLINE\n5\n \n5\nH2\n8\n \n8\nL2\n0\nENDSEC\n0\nEOF\n",
  )
  let parsed = parse_entities(parse_sections(input))
  assert_eq(parsed.entities.length(), 1)
  assert_eq(parsed.entities[0].in_block, true)
  assert_eq(parsed.entities[0].handle, None)
  assert_eq(parsed.entities[0].layer, None)
  assert_eq(parsed.issues.length(), 3)
  assert_eq(parsed.issues[0].code, "RECORD_OUTSIDE_BLOCK")
  assert_eq(parsed.issues[1].code, "DUPLICATE_HANDLE")
  assert_eq(parsed.issues[2].code, "DUPLICATE_LAYER")
}

///|
test "blank record kind diagnosed, normal block and insert are preserved" {
  let input = tokenize_dxf(
    "0\nSECTION\n2\nBLOCKS\n0\nBLOCK\n2\nB1\n0\nLINE\n8\nCUT\n0\nENDBLK\n0\nENDSEC\n0\nSECTION\n2\nENTITIES\n0\nINSERT\n2\nB1\n0\n \n0\nENDSEC\n0\nEOF\n",
  )
  let parsed = parse_entities(parse_sections(input))
  assert_eq(parsed.entities.length(), 3)
  assert_eq(parsed.entities[0].kind, "LINE")
  assert_eq(parsed.entities[0].in_block, true)
  assert_eq(parsed.entities[1].kind, "INSERT")
  assert_eq(parsed.entities[1].in_block, false)
  assert_eq(parsed.entities[2].kind, "")
  assert_eq(parsed.issues.length(), 1)
  assert_eq(parsed.issues[0].code, "EMPTY_ENTITY_KIND")
}

///|
test "synthetic example entity handles and layers match expectations" {
  let res = parse_entities(
    parse_sections(
      tokenize_dxf(
        "0\nSECTION\n2\nHEADER\n9\n$ACADVER\n1\nAC1015\n0\nENDSEC\n0\nSECTION\n2\nTABLES\n0\nTABLE\n2\nLAYER\n70\n3\n0\nLAYER\n5\n10\n2\n0\n70\n0\n62\n7\n6\nCONTINUOUS\n370\n-3\n0\nLAYER\n5\n11\n2\nCUT\n70\n0\n62\n1\n6\nCONTINUOUS\n370\n25\n0\nLAYER\n5\n12\n2\nNOT_USED\n70\n0\n62\n2\n6\nCONTINUOUS\n370\n-3\n0\nENDTAB\n0\nENDSEC\n0\nSECTION\n2\nBLOCKS\n0\nENDSEC\n0\nSECTION\n2\nENTITIES\n0\nLINE\n5\n20\n8\nCUT\n10\n0\n20\n0\n30\n0\n11\n100\n21\n0\n31\n0\n370\n-1\n0\nCIRCLE\n5\n21\n8\n0\n10\n50\n20\n50\n30\n0\n40\n10\n370\n-1\n0\nENDSEC\n0\nEOF\n",
      ),
    ),
  )
  assert_eq(res.issues.length(), 0)
  assert_eq(res.entities.length(), 2)
  assert_eq(res.entities[0].kind, "LINE")
  assert_eq(res.entities[0].handle, Some("20"))
  assert_eq(res.entities[0].layer, Some("CUT"))
  assert_eq(res.entities[1].kind, "CIRCLE")
  assert_eq(res.entities[1].handle, Some("21"))
  assert_eq(res.entities[1].layer, Some("0"))
}
