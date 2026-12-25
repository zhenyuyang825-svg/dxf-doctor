"""End-to-end CLI smoke tests. Uses only Python stdlib and the installed MoonBit SDK."""
from pathlib import Path
import hashlib, json, re, subprocess, tempfile, os

ROOT = Path(__file__).resolve().parents[1]
MOON = os.environ.get("MOON_EXE", "moon")
BASE = [MOON, "run", "--target", "wasm", "cmd/main", "--"]
checks = []
def check(name, condition):
    assert condition, name
    checks.append(name)
def run(*args):
    return subprocess.run(BASE + list(map(str, args)), cwd=ROOT, capture_output=True, encoding="utf-8", errors="strict", timeout=60)
def reports(path, expected_exit, required=(), extra=()):
    original = hashlib.sha256(path.read_bytes()).hexdigest()
    j = run(path, "--format", "json", *extra)
    md = run(path, "--format", "markdown", *extra)
    check(path.name + " exit codes", j.returncode == md.returncode == expected_exit)
    data = json.loads(j.stdout)
    check(path.name + " schema/source", data["schema_version"] == 1 and data["source_name"] == path.name)
    issues = data["issues"]
    totals = {s: sum(i["severity"] == s for i in issues) for s in ("error", "warning", "info")}
    check(path.name + " count consistency", data["issue_total"] == len(issues) and data["severity_counts"] == totals and f"Issues: {len(issues)} | error: {totals['error']} | warning: {totals['warning']} | info: {totals['info']}" in md.stdout)
    headers = re.findall(r"^### Issue (\d+): (.+?) \((error|warning|info), (P[012])\)$", md.stdout, re.M)
    actual = [(int(index), rule.replace(r"\_", "_"), severity, category) for index, rule, severity, category in headers]
    check(path.name + " stable issue order", actual == [(i["issue_index"],i["rule_id"],i["severity"],i["category"]) for i in issues])
    check(path.name + " required diagnostic codes", set(required).issubset({i["rule_id"] for i in issues}))
    check(path.name + " location matches", all(i["location"]["line"] == i["line"] for i in issues))
    check(path.name + " input unchanged", hashlib.sha256(path.read_bytes()).hexdigest() == original)
    return data

def main():
    fixtures=ROOT/"tests"/"fixtures"
    d=reports(fixtures/"valid-minimal.dxf",0)
    check("minimal LINE count and no errors",d["entity_counts"].get("LINE")==1 and d["severity_counts"]["error"]==0)
    reports(fixtures/"truncated.dxf",1,("UNTERMINATED_SECTION","MISSING_EOF"))
    reports(fixtures/"missing-eof.dxf",1,("MISSING_EOF",))
    reports(fixtures/"odd-lines.dxf",1,("DANGLING_CODE",))
    example=ROOT/"examples"/"synthetic-basic.dxf"
    d=reports(example,0,("DXF-LAYER-002",))
    check("synthetic counts and unused candidate",d["entity_counts"]=={"LINE":1,"CIRCLE":1} and [(i["layer"],i["severity"]) for i in d["issues"]]==[("NOT_USED","info")])
    d=reports(example,0,extra=("--allow-layer","not_used"))
    check("allowlist suppresses candidate",d["issue_total"]==0)
    dims=reports(ROOT/"examples"/"synthetic-dimensions.dxf",0,("DXF-DIM-001",))
    check("only near-identical complete same-layout dimension flagged",dims["entity_counts"].get("DIMENSION")==5 and [(i["rule_id"],i["entity_handle"],i["severity"]) for i in dims["issues"]]==[("DXF-DIM-001","B","warning")])
    tight=reports(ROOT/"examples"/"synthetic-dimensions.dxf",0,extra=("--dimension-tolerance","0.0000001"))
    check("tight tolerance suppresses near duplicate",tight["issue_total"]==0)
    pref=reports(example,0,("DXF-LAYER-003",),extra=("--layer-prefix","cut"))
    check("opt-in warning with raw evidence",[(i["layer"],i["severity"],i["evidence"]["rawValue"]) for i in pref["issues"] if i["rule_id"]=="DXF-LAYER-003"]==[("NOT_USED","warning","NOT_USED")])
    exempt=reports(example,0,extra=("--layer-prefix","CUT","--allow-layer","NOT_USED"))
    check("allow-layer exempts from both rules",exempt["issue_total"]==0)
    multi=reports(example,0,extra=("--layer-prefix","cut","--layer-prefix","not_"))
    check("multiple case-insensitive prefixes match",all(i["rule_id"]!="DXF-LAYER-003" for i in multi["issues"]))
    expected=reports(ROOT/"examples"/"synthetic-dimensions.dxf",0,("DXF-DIM-002",),extra=("--expect-dimensions","cut","6","--expect-dimensions","CUT","7"))
    expectation=[i for i in expected["issues"] if i["rule_id"]=="DXF-DIM-002"]
    check("configured expectation exactly one, counts observed records",len(expectation)==1 and expectation[0]["layer"]=="CUT" and expectation[0]["severity"]=="warning" and "minimum 7" in expectation[0]["expected"] and "Observed 5" in expectation[0]["actual"])
    sample=ROOT/"examples"/"synthetic-dimensions.dxf"
    sample_json=run(sample,"--format","json","--expect-dimensions","CUT","6")
    sample_md=run(sample,"--format","markdown","--expect-dimensions","CUT","6")
    check("published demo JSON matches real CLI",sample_json.returncode==0 and json.loads(sample_json.stdout)==json.loads((ROOT/"examples"/"reports"/"synthetic-dimensions.json").read_text(encoding="utf-8")))
    check("published demo Markdown matches real CLI",sample_md.returncode==0 and sample_md.stdout.rstrip("\r\n")==(ROOT/"examples"/"reports"/"synthetic-dimensions.md").read_text(encoding="utf-8").rstrip("\r\n"))
    satisfied=reports(ROOT/"examples"/"synthetic-dimensions.dxf",0,extra=("--expect-dimensions","CUT","5"))
    check("satisfied expectation produces no missing warning",all(i["rule_id"]!="DXF-DIM-002" for i in satisfied["issues"]))
    zero=reports(example,0,("DXF-DIM-002",),extra=("--expect-dimensions","CUT","1"))
    check("no dimensions on explicitly required layer",any(i["rule_id"]=="DXF-DIM-002" and "Observed 0" in i["actual"] for i in zero["issues"]))
    malformed=reports(fixtures/"truncated.dxf",1,extra=("--expect-dimensions","CUT","1"))
    check("malformed drawing does not infer missing dimensions",all(i["rule_id"]!="DXF-DIM-002" for i in malformed["issues"]))
    with tempfile.TemporaryDirectory(prefix="dxf-doctor-cli-") as tmp:
        tmp=Path(tmp)
        bad=tmp/"bad weights.dxf"
        bad.write_text("0\nSECTION\n2\nENTITIES\n0\nLINE\n5\nA\n8\n0\n370\n37\n370\n25.5\n0\nENDSEC\n0\nEOF\n",encoding="utf-8")
        data=reports(bad,1,("DXF-LW-001","DXF-LW-002"))
        check("lineweight evidence",[(i["line"],i["evidence"]["rawValue"]) for i in data["issues"]]==[(11,"37"),(13,"25.5")])
        binary=tmp/"binary.dxf"
        binary.write_bytes(b"AutoCAD Binary DXF\r\n\x1a\x00")
        b=reports(binary,1,("BINARY_DXF",))
        check("binary DXF does not infer missing text EOF",[i["rule_id"] for i in b["issues"]]==["BINARY_DXF"])
        missing=run(tmp/"not-found.dxf")
        check("missing file exit 2",missing.returncode==2 and not missing.stdout.strip() and "Could not read" in missing.stderr)
    # Independent DeepSeek review: comments, binary-only diagnostic, Unicode uncertainty.
    with tempfile.TemporaryDirectory(prefix="dxf-doctor-review-") as directory:
        root=Path(directory)
        comment=root/"comment.dxf"
        comment.write_text("0\nSECTION\n999\nnote\n999\nsecond note\n2\nENTITIES\n0\nENDSEC\n0\nEOF\n999\ntrailing comment\n",encoding="utf-8")
        d=reports(comment,0)
        check("comments before section name and after EOF are ignored",d["issue_total"]==0)
        comment.write_text("0\nSECTION\n999\nnote\n0\nENDSEC\n0\nEOF\n",encoding="utf-8")
        reports(comment,1,("MISSING_SECTION_NAME",))
        comment.write_text("0\nEOF\n999\nnote\n0\nLINE\n",encoding="utf-8")
        d=reports(comment,1,("DATA_AFTER_EOF",))
        check("trailing actual data retains line after comment",[(i["rule_id"],i["line"]) for i in d["issues"]]==[("DATA_AFTER_EOF",5)])
        unicode=root/"unicode.dxf"
        unicode.write_text("0\nSECTION\n2\nTABLES\n0\nTABLE\n2\nLAYER\n0\nLAYER\n2\n\u00c4\n0\nENDTAB\n0\nENDSEC\n0\nSECTION\n2\nENTITIES\n0\nLINE\n8\n\u00e4\n0\nENDSEC\n0\nEOF\n",encoding="utf-8")
        d=reports(unicode,0,extra=("--layer-prefix","\u00e4"))
        check("Unicode name does not imply unused or prefix violation",d["issue_total"]==0)
        unicode.write_text("0\nSECTION\n2\nENTITIES\n0\nDIMENSION\n8\n\u00e4\n0\nENDSEC\n0\nEOF\n",encoding="utf-8")
        d=reports(unicode,0,extra=("--expect-dimensions","\u00c4","1"))
        check("uncertain Unicode count is information only",[(i["rule_id"],i["severity"]) for i in d["issues"]]==[("DXF-DIM-002","info")])
        d=reports(unicode,0,extra=("--expect-dimensions","\u00e4","1"))
        check("exact Unicode spelling contributes to observed count",d["issue_total"]==0)

    check("help exit 0",run("--help").returncode==0)
    check("absent input exit 2",run().returncode==2)
    check("bad format exit 2",run(example,"--format","xml").returncode==2)
    for args in (("--allow-layer",),("--allow-layer",""),("--allow-layer"," "),("--allow-layer","--bogus"),("--allow-layer","--help")):
        result=run(example,*args)
        check("missing or option-shaped allowance "+repr(args),result.returncode==2 and not result.stdout.strip() and "Missing --allow-layer" in result.stderr)
    check("missing prefix exit 2",run(example,"--layer-prefix").returncode==2)
    check("blank prefix exit 2",run(example,"--layer-prefix"," ").returncode==2)
    check("next flag not prefix",run(example,"--layer-prefix","--format","json").returncode==2)
    check("missing tolerance exit 2",run(example,"--dimension-tolerance").returncode==2)
    for invalid in ("0","-0.1","NaN","Infinity","abc","1e999","1e-999",""):
        check("invalid tolerance rejected: "+repr(invalid),run(example,"--dimension-tolerance",invalid).returncode==2)
    for args in (("--expect-dimensions",),("--expect-dimensions","CUT"),("--expect-dimensions"," ","2"),("--expect-dimensions","CUT","0"),("--expect-dimensions","CUT","-1"),("--expect-dimensions","CUT","1.5"),("--expect-dimensions","CUT","2147483648")):
        check("invalid dimension expectation "+repr(args),run(example,*args).returncode==2)
    print(f"CLI smoke: {len(checks)}/{len(checks)} passed")

if __name__=="__main__":
    main()
