///|
fn basename(path : String) -> String {
  let mut last = StringBuilder()
  for ch in path {
    if ch == '/' || ch == '\\' {
      last = StringBuilder()
    } else {
      last.write_char(ch)
    }
  }
  let name = last.to_string()
  if name == "" {
    "input.dxf"
  } else {
    name
  }
}

///|
let usage : String = "Usage: dxf-doctor <file.dxf> [--format json|markdown] [--allow-layer NAME ...] [--layer-prefix PREFIX ...] [--dimension-tolerance VALUE] [--expect-dimensions LAYER MIN ...]\nRead-only ASCII DXF inspection. Output to stdout; errors to stderr. Exit 0 no error findings, 1 inspection errors, 2 usage or I/O failure.\n"

///|
async fn cli_error(message : String) -> Unit {
  @stdio.stderr.text.write(message + "\n" + usage)
  @env.exit(2)
}

///|
async fn main {
  let args = @env.args()
  let mut input : String? = None
  let mut format = "json"
  let allowlist : Array[String] = []
  let layer_prefixes : Array[String] = []
  let dimension_expectations : Array[@lib.DimensionExpectation] = []
  let mut dimension_tolerance = @lib.default_dimension_tolerance
  let mut i = 1
  let mut positional_only = false
  while i < args.length() {
    let arg = args[i]
    if !positional_only && (arg == "--help" || arg == "-h") {
      @stdio.stdout.text.write(usage)
      return
    } else if !positional_only && arg == "--" {
      positional_only = true
      i += 1
    } else if !positional_only && arg == "--format" {
      if i + 1 >= args.length() {
        cli_error("Missing --format value")
        return
      }
      format = args[i + 1]
      if format != "json" && format != "markdown" {
        cli_error("Unknown report format")
        return
      }
      i += 2
    } else if !positional_only && arg == "--allow-layer" {
      if i + 1 >= args.length() ||
        args[i + 1].trim().to_owned() == "" ||
        args[i + 1].has_prefix("--") {
        cli_error("Missing --allow-layer name")
        return
      }
      allowlist.push(args[i + 1])
      i += 2
    } else if !positional_only && arg == "--layer-prefix" {
      if i + 1 >= args.length() ||
        args[i + 1].trim().to_owned() == "" ||
        args[i + 1].has_prefix("--") {
        cli_error("Missing --layer-prefix value")
        return
      }
      layer_prefixes.push(args[i + 1])
      i += 2
    } else if !positional_only && arg == "--dimension-tolerance" {
      if i + 1 >= args.length() {
        cli_error("Missing --dimension-tolerance value")
        return
      }
      match @lib.parse_positive_tolerance(args[i + 1]) {
        None => {
          cli_error(
            "Invalid --dimension-tolerance: must be a positive finite number",
          )
          return
        }
        Some(v) => dimension_tolerance = v
      }
      i += 2
    } else if !positional_only && arg == "--expect-dimensions" {
      if i + 2 >= args.length() ||
        args[i + 1].trim().to_owned() == "" ||
        args[i + 1].has_prefix("--") {
        cli_error("Usage: --expect-dimensions LAYER MIN")
        return
      }
      match @lib.parse_dimension_minimum(args[i + 2]) {
        None => {
          cli_error(
            "Invalid --expect-dimensions minimum: must be a positive integer",
          )
          return
        }
        Some(n) =>
          dimension_expectations.push({ layer: args[i + 1], min_count: n, })
      }
      i += 3
    } else if !positional_only && arg.has_prefix("-") {
      cli_error("Unknown argument: " + arg)
      return
    } else {
      match input {
        Some(_) => {
          cli_error("Provide exactly one DXF input file")
          return
        }
        None => input = Some(arg)
      }
      i += 1
    }
  }
  match input {
    None => cli_error("DXF input file required")
    Some(path) =>
      try {
        let text = @fs.read_text(path)
        let report = @lib.inspect_dxf_with_expectations(
          basename(path),
          text,
          allowlist,
          layer_prefixes,
          dimension_tolerance,
          dimension_expectations,
        )
        let result = if format == "json" {
          @lib.report_json(report)
        } else {
          @lib.report_markdown(report)
        }
        @stdio.stdout.text.write(result + "\n")
        for issue in report.issues {
          if issue.severity == "error" {
            @env.exit(1)
          }
        }
      } catch {
        e => {
          @stdio.stderr.text.write(
            "Could not read or process the input DXF file.\n",
          )
          ignore(e)
          @env.exit(2)
        }
      }
  }
}
