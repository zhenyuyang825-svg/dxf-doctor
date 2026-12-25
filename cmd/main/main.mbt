///|
fn basename(path : String) -> String {
  let mut last = StringBuilder()
  for ch in path {
    if ch == '/' || ch == '\\' { last = StringBuilder() }
    else { last.write_char(ch) }
  }
  let name = last.to_string()
  if name == "" { "input.dxf" } else { name }
}

///|
let usage : String = "Usage: dxf-doctor <file.dxf> [--format json|markdown] [--allow-layer NAME ...]\nRead-only ASCII DXF inspection. Output to stdout; errors to stderr. Exit 0 no error findings, 1 inspection errors, 2 usage or I/O failure.\n"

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
      if i + 1 >= args.length() { cli_error("Missing --format value"); return }
      format = args[i+1]
      if format != "json" && format != "markdown" { cli_error("Unknown report format"); return }
      i += 2
    } else if !positional_only && arg == "--allow-layer" {
      if i + 1 >= args.length() || args[i+1] == "" { cli_error("Missing --allow-layer name"); return }
      allowlist.push(args[i+1]); i += 2
    } else if !positional_only && arg.has_prefix("-") {
      cli_error("Unknown argument: " + arg); return
    } else {
      match input { Some(_) => { cli_error("Provide exactly one DXF input file"); return }; None => input = Some(arg) }
      i += 1
    }
  }
  match input {
    None => cli_error("DXF input file required")
    Some(path) => {
      try {
        let text = @fs.read_text(path)
        let report = @lib.inspect_dxf(basename(path),text,allowlist)
        let result = if format == "json" { @lib.report_json(report) } else { @lib.report_markdown(report) }
        @stdio.stdout.text.write(result + "\n")
        for issue in report.issues {
          if issue.severity == "error" { @env.exit(1) }
        }
      } catch {
        e => {
          @stdio.stderr.text.write("Could not read or process the input DXF file.\n")
          ignore(e)
          @env.exit(2)
        }
      }
    }
  }
}
