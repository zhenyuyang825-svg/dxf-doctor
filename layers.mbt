///|
#derive(Debug, Eq)
pub(all) struct DxfLayer {
  name : String?
  line : Int32
  handle : String?
  groups : Array[GroupPair]
}

///|
#derive(Debug, Eq)
pub(all) struct DxfLayers {
  layers : Array[DxfLayer]
  issues : Array[ParseIssue]
}

///|
pub fn parse_layers(input : DxfSections) -> DxfLayers {
  let layers : Array[DxfLayer] = []
  let issues : Array[ParseIssue] = []

  for issue in input.issues {
    issues.push(issue)
  }

  for section in input.sections {
    if normalize_keyword(section.name) != "TABLES" {
      continue
    }

    let mut in_table = false
    let mut table_name = ""
    let mut table_line = 0
    let mut expecting_table_name = false

    let mut in_layer = false
    let mut layer_line = 0
    let mut layer_name : String? = None
    let mut layer_name_seen = false
    let mut layer_handle : String? = None
    let mut layer_handle_seen = false
    let mut layer_groups : Array[GroupPair] = []

    let finalize_layer = fn() {
      if in_layer {
        if !layer_name_seen {
          issues.push(ParseIssue::{
            code: "LAYER_MISSING_NAME",
            line: layer_line,
            message: "LAYER record is missing group 2 name",
          })
        }
        layers.push(DxfLayer::{
          name: layer_name,
          line: layer_line,
          handle: layer_handle,
          groups: layer_groups,
        })
        in_layer = false
        layer_line = 0
        layer_name = None
        layer_name_seen = false
        layer_handle = None
        layer_handle_seen = false
        layer_groups = []
      }
    }

    for pair in section.groups {
      if expecting_table_name {
        if pair.code == 999 {
          continue
        }
        if pair.code == 2 {
          let normalized = normalize_keyword(pair.value)
          if normalized == "" {
            issues.push(ParseIssue::{
              code: "TABLE_MISSING_NAME",
              line: pair.line,
              message: "TABLE header has blank group 2 table name",
            })
          }
          table_name = normalized
          expecting_table_name = false
          continue
        }
        issues.push(ParseIssue::{
          code: "TABLE_MISSING_NAME",
          line: table_line,
          message: "TABLE header is missing immediate group 2 table name",
        })
        expecting_table_name = false
      }

      if pair.code == 0 {
        finalize_layer()
        let kw = normalize_keyword(pair.value)
        if kw == "TABLE" {
          if in_table {
            issues.push(ParseIssue::{
              code: "NESTED_TABLE",
              line: pair.line,
              message: "Nested TABLE encountered before ENDTAB",
            })
          }
          in_table = true
          table_name = ""
          table_line = pair.line
          expecting_table_name = true
        } else if kw == "ENDTAB" {
          if !in_table {
            issues.push(ParseIssue::{
              code: "STRAY_ENDTAB",
              line: pair.line,
              message: "ENDTAB encountered without an open TABLE",
            })
          } else {
            in_table = false
            table_name = ""
            table_line = 0
          }
        } else if kw == "LAYER" {
          if in_table && table_name == "LAYER" {
            in_layer = true
            layer_line = pair.line
            layer_name = None
            layer_name_seen = false
            layer_handle = None
            layer_handle_seen = false
            layer_groups = []
          }
        }
      } else if in_layer {
        layer_groups.push(pair)
        if pair.code == 2 {
          if !layer_name_seen {
            layer_name_seen = true
            let trimmed = trim_ascii(pair.value)
            if trimmed == "" {
              issues.push(ParseIssue::{
                code: "LAYER_BLANK_NAME",
                line: pair.line,
                message: "LAYER record has blank group 2 name",
              })
            } else {
              layer_name = Some(trimmed)
            }
          } else {
            issues.push(ParseIssue::{
              code: "LAYER_DUPLICATE_NAME",
              line: pair.line,
              message: "LAYER record has repeated group 2 name",
            })
          }
        } else if pair.code == 5 {
          if !layer_handle_seen {
            layer_handle_seen = true
            let trimmed = trim_ascii(pair.value)
            if trimmed != "" {
              layer_handle = Some(trimmed)
            }
          } else {
            issues.push(ParseIssue::{
              code: "LAYER_DUPLICATE_HANDLE",
              line: pair.line,
              message: "LAYER record has repeated group 5 handle",
            })
          }
        }
      }
    }

    finalize_layer()

    if expecting_table_name {
      issues.push(ParseIssue::{
        code: "TABLE_MISSING_NAME",
        line: table_line,
        message: "TABLE header is missing immediate group 2 table name",
      })
    }
    if in_table {
      issues.push(ParseIssue::{
        code: "UNTERMINATED_TABLE",
        line: table_line,
        message: "TABLE was not closed with ENDTAB",
      })
    }
  }

  DxfLayers::{ layers, issues, }
}

///|
test "parse_layers extracts valid LAYER records and skips other tables" {
  let input = DxfSections::{
    sections: [
      DxfSection::{
        name: "HEADER",
        line: 1,
        groups: [GroupPair::{ code: 9, value: "$ACADVER", line: 2, }],
      },
      DxfSection::{
        name: "TABLES",
        line: 10,
        groups: [
          GroupPair::{ code: 0, value: "TABLE", line: 11, },
          GroupPair::{ code: 2, value: "LTYPE", line: 12, },
          GroupPair::{ code: 0, value: "LTYPE", line: 13, },
          GroupPair::{ code: 2, value: "CONTINUOUS", line: 14, },
          GroupPair::{ code: 0, value: "ENDTAB", line: 15, },
          GroupPair::{ code: 0, value: "TABLE", line: 20, },
          GroupPair::{ code: 999, value: "layer table comment", line: 21, },
          GroupPair::{ code: 2, value: "LAYER", line: 22, },
          GroupPair::{ code: 0, value: "LAYER", line: 23, },
          GroupPair::{ code: 5, value: " 1A ", line: 24, },
          GroupPair::{ code: 2, value: " 0 ", line: 25, },
          GroupPair::{ code: 62, value: "7", line: 26, },
          GroupPair::{ code: 0, value: "LAYER", line: 27, },
          GroupPair::{ code: 2, value: "WALLS", line: 28, },
          GroupPair::{ code: 0, value: "ENDTAB", line: 29, },
        ],
      },
    ],
    issues: [],
  }

  let result = parse_layers(input)
  assert_eq(result.issues.length(), 0)
  assert_eq(result.layers.length(), 2)
  assert_eq(result.layers[0].name, Some("0"))
  assert_eq(result.layers[0].handle, Some("1A"))
  assert_eq(result.layers[0].line, 23)
  assert_eq(result.layers[0].groups.length(), 3)
  assert_eq(result.layers[1].name, Some("WALLS"))
  assert_eq(result.layers[1].handle, None)
  assert_eq(result.layers[1].line, 27)
}

///|
test "parse_layers handles empty or missing optional TABLES and LAYER" {
  let empty = parse_layers(DxfSections::{ sections: [], issues: [], })
  assert_eq(empty.layers.length(), 0)
  assert_eq(empty.issues.length(), 0)

  let no_layer_table = parse_layers(DxfSections::{
    sections: [
      DxfSection::{
        name: "TABLES",
        line: 1,
        groups: [
          GroupPair::{ code: 0, value: "TABLE", line: 2, },
          GroupPair::{ code: 2, value: "STYLE", line: 3, },
          GroupPair::{ code: 0, value: "ENDTAB", line: 4, },
        ],
      },
    ],
    issues: [],
  })
  assert_eq(no_layer_table.layers.length(), 0)
  assert_eq(no_layer_table.issues.length(), 0)
}

///|
test "parse_layers reports missing, blank, and duplicate name and handle" {
  let input = DxfSections::{
    sections: [
      DxfSection::{
        name: "TABLES",
        line: 1,
        groups: [
          GroupPair::{ code: 0, value: "TABLE", line: 2, },
          GroupPair::{ code: 2, value: "LAYER", line: 3, },
          GroupPair::{ code: 0, value: "LAYER", line: 4, },
          GroupPair::{ code: 62, value: "1", line: 5, },
          GroupPair::{ code: 0, value: "LAYER", line: 6, },
          GroupPair::{ code: 2, value: "   ", line: 7, },
          GroupPair::{ code: 2, value: "SECOND", line: 8, },
          GroupPair::{ code: 5, value: "AA", line: 9, },
          GroupPair::{ code: 5, value: "BB", line: 10, },
          GroupPair::{ code: 0, value: "ENDTAB", line: 11, },
        ],
      },
    ],
    issues: [],
  }

  let result = parse_layers(input)
  assert_eq(result.layers.length(), 2)
  assert_eq(result.layers[0].name, None)
  assert_eq(result.layers[1].name, None)
  assert_eq(result.layers[1].handle, Some("AA"))
  assert_eq(result.issues.length(), 4)
  assert_eq(result.issues[0].code, "LAYER_MISSING_NAME")
  assert_eq(result.issues[0].line, 4)
  assert_eq(result.issues[1].code, "LAYER_BLANK_NAME")
  assert_eq(result.issues[1].line, 7)
  assert_eq(result.issues[2].code, "LAYER_DUPLICATE_NAME")
  assert_eq(result.issues[2].line, 8)
  assert_eq(result.issues[3].code, "LAYER_DUPLICATE_HANDLE")
  assert_eq(result.issues[3].line, 10)
}

///|
test "parse_layers reports stray ENDTAB, nested TABLE, and unterminated TABLE" {
  let input = DxfSections::{
    sections: [
      DxfSection::{
        name: "TABLES",
        line: 1,
        groups: [
          GroupPair::{ code: 0, value: "ENDTAB", line: 2, },
          GroupPair::{ code: 0, value: "TABLE", line: 3, },
          GroupPair::{ code: 2, value: "LTYPE", line: 4, },
          GroupPair::{ code: 0, value: "TABLE", line: 5, },
          GroupPair::{ code: 2, value: "LAYER", line: 6, },
          GroupPair::{ code: 0, value: "LAYER", line: 7, },
          GroupPair::{ code: 2, value: "A", line: 8, },
        ],
      },
    ],
    issues: [],
  }

  let result = parse_layers(input)
  assert_eq(result.layers.length(), 1)
  assert_eq(result.layers[0].name, Some("A"))
  assert_eq(result.issues.length(), 3)
  assert_eq(result.issues[0].code, "STRAY_ENDTAB")
  assert_eq(result.issues[0].line, 2)
  assert_eq(result.issues[1].code, "NESTED_TABLE")
  assert_eq(result.issues[1].line, 5)
  assert_eq(result.issues[2].code, "UNTERMINATED_TABLE")
  assert_eq(result.issues[2].line, 5)
}

///|
test "parse_layers inherits input issues without mutating input" {
  let prior = ParseIssue::{
    code: "PRIOR_ISSUE",
    line: 1,
    message: "Existing issue",
  }
  let input = DxfSections::{
    sections: [
      DxfSection::{
        name: "TABLES",
        line: 2,
        groups: [GroupPair::{ code: 0, value: "ENDTAB", line: 3, }],
      },
    ],
    issues: [prior],
  }

  let result = parse_layers(input)
  assert_eq(input.issues.length(), 1)
  assert_eq(result.issues.length(), 2)
  assert_eq(result.issues[0], prior)
  assert_eq(result.issues[1].code, "STRAY_ENDTAB")
}

///|
test "parse_layers ignores unknown records and preserves raw groups" {
  let raw_name = GroupPair::{ code: 2, value: "  Layer_A  ", line: 7, }
  let raw_handle = GroupPair::{ code: 5, value: " 10 ", line: 8, }
  let raw_color = GroupPair::{ code: 62, value: "7", line: 9, }

  let input = DxfSections::{
    sections: [
      DxfSection::{
        name: "TABLES",
        line: 1,
        groups: [
          GroupPair::{ code: 0, value: "TABLE", line: 2, },
          GroupPair::{ code: 2, value: "LAYER", line: 3, },
          GroupPair::{ code: 0, value: "UNKNOWN_REC", line: 4, },
          GroupPair::{ code: 2, value: "IGNORED", line: 5, },
          GroupPair::{ code: 0, value: "LAYER", line: 6, },
          raw_name,
          raw_handle,
          raw_color,
          GroupPair::{ code: 0, value: "ENDTAB", line: 10, },
        ],
      },
    ],
    issues: [],
  }

  let result = parse_layers(input)
  assert_eq(result.issues.length(), 0)
  assert_eq(result.layers.length(), 1)
  assert_eq(result.layers[0].name, Some("Layer_A"))
  assert_eq(result.layers[0].handle, Some("10"))
  assert_eq(result.layers[0].groups, [raw_name, raw_handle, raw_color])
}

///|
test "synthetic example declared layers match expected names" {
  let res = parse_layers(
    parse_sections(
      tokenize_dxf(
        "0\nSECTION\n2\nHEADER\n9\n$ACADVER\n1\nAC1015\n0\nENDSEC\n0\nSECTION\n2\nTABLES\n0\nTABLE\n2\nLAYER\n70\n3\n0\nLAYER\n5\n10\n2\n0\n70\n0\n62\n7\n6\nCONTINUOUS\n370\n-3\n0\nLAYER\n5\n11\n2\nCUT\n70\n0\n62\n1\n6\nCONTINUOUS\n370\n25\n0\nLAYER\n5\n12\n2\nNOT_USED\n70\n0\n62\n2\n6\nCONTINUOUS\n370\n-3\n0\nENDTAB\n0\nENDSEC\n0\nSECTION\n2\nBLOCKS\n0\nENDSEC\n0\nSECTION\n2\nENTITIES\n0\nLINE\n5\n20\n8\nCUT\n10\n0\n20\n0\n30\n0\n11\n100\n21\n0\n31\n0\n370\n-1\n0\nCIRCLE\n5\n21\n8\n0\n10\n50\n20\n50\n30\n0\n40\n10\n370\n-1\n0\nENDSEC\n0\nEOF\n",
      ),
    ),
  )
  assert_eq(res.issues.length(), 0)
  assert_eq(res.layers.length(), 3)
  assert_eq(res.layers[0].name, Some("0"))
  assert_eq(res.layers[1].name, Some("CUT"))
  assert_eq(res.layers[2].name, Some("NOT_USED"))
}

///|
test "symbol table capacity is not actual entry count and missing name is recovered" {
  let text = "0\nSECTION\n2\nTABLES\n0\nTABLE\n5\nAA\n0\nENDTAB\n0\nTABLE\n2\nLAYER\n5\nBB\n100\nAcDbSymbolTable\n70\n99\n0\nLAYER\n2\nCUT\n0\nENDTAB\n0\nENDSEC\n0\nEOF\n"
  let result = parse_layers(parse_sections(tokenize_dxf(text)))
  assert_eq(result.layers.length(), 1)
  assert_eq(result.layers[0].name, Some("CUT"))
  assert_eq(result.issues.length(), 1)
  assert_eq(result.issues[0].code, "TABLE_MISSING_NAME")
}
