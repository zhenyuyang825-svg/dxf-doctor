param([string]$ChromePath = "C:\Program Files\Google\Chrome\Application\chrome.exe", [string]$CliReportPath = "")
$ErrorActionPreference = 'Stop'
$root=Split-Path -Parent $PSScriptRoot
if(-not (Test-Path -LiteralPath $ChromePath)){ throw 'Chrome executable not found; pass -ChromePath.' }
$scratch=Join-Path ([IO.Path]::GetTempPath()) ('dxf-doctor-ui-'+[guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $scratch | Out-Null
$html=Get-Content -LiteralPath (Join-Path $root 'web\report-viewer.html') -Raw -Encoding UTF8
$js=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'report-viewer-smoke.js') -Raw -Encoding UTF8
if($CliReportPath){
  $encoded=[Convert]::ToBase64String([IO.File]::ReadAllBytes((Resolve-Path -LiteralPath $CliReportPath).Path))
  $js="window.__cliReportText = new TextDecoder().decode(Uint8Array.from(atob('$encoded'), c => c.charCodeAt(0)));`n"+$js
}
$file=Join-Path $scratch 'test.html'
[IO.File]::WriteAllText($file,$html.Replace('</body>',('<script>'+ $js +'</script></body>')),[Text.UTF8Encoding]::new($false))
$url=([uri]$file).AbsoluteUri
$out=& $ChromePath --headless --disable-gpu --disable-background-networking --disable-sync --no-first-run "--user-data-dir=$scratch\profile" --virtual-time-budget=5000 --dump-dom $url 2> (Join-Path $scratch 'chrome-stderr.txt') | Out-String
$m=[regex]::Match($out,'(?s)<pre id="TEST-RESULT">(.*?)</pre>')
if(-not $m.Success){throw "Browser smoke test did not report results. Scratch: $scratch"}
$result=[System.Net.WebUtility]::HtmlDecode($m.Groups[1].Value)|ConvertFrom-Json
$result|ConvertTo-Json -Depth 5
if($result.passed -ne $result.total -or $result.total -lt 12){throw 'Smoke test failed'}