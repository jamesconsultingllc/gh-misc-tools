# Shared helpers for the Pester tests.
# Every test replaces gh with Invoke-GhMock. No test uses the network.

function Initialize-GhMock {
    $global:GhMockRoutes = @{}
    $global:GhMockPatterns = [Collections.Generic.List[object]]::new()
    $global:GhMockCalls = [Collections.Generic.List[object]]::new()
}

function New-GhResult {
    param([int]$Code = 0, $Json, [string]$Err = '')
    $out = ''
    if ($null -ne $Json) {
        $out = if ($Json -is [string]) { $Json } else { $Json | ConvertTo-Json -Depth 10 -Compress }
    }
    [pscustomobject]@{ Code = $Code; Out = $out; Err = $Err }
}

function New-GhError {
    param([int]$Status, [string]$Text = 'Error')
    New-GhResult -Code 1 -Err "gh: $Text (HTTP $Status)"
}

function New-GhContent {
    param([string]$Path, [string]$Text, [string]$Sha = ('b' * 40))
    @{
        type     = 'file'
        path     = $Path
        sha      = $Sha
        encoding = 'base64'
        content  = [Convert]::ToBase64String([Text.UTF8Encoding]::new($false).GetBytes($Text))
    }
}

# Register a response for "METHOD path". The value is a result from
# New-GhResult or New-GhError, or a script block that receives the request
# body and returns one.
function Set-GhRoute {
    param([string]$Key, $Response)
    $global:GhMockRoutes[$Key] = $Response
}

# Same as Set-GhRoute, for keys that match a regular expression. Exact
# routes win over patterns.
function Add-GhPatternRoute {
    param([string]$Pattern, $Response)
    $global:GhMockPatterns.Add([pscustomobject]@{ Pattern = $Pattern; Response = $Response })
}

# Stands in for "gh api -X METHOD path [--input file]".
function Invoke-GhMock {
    param([object[]]$Arguments)
    $method = 'GET'
    $path = $null
    $body = $null
    for ($i = 1; $i -lt $Arguments.Count; $i++) {
        $arg = [string]$Arguments[$i]
        if ($arg -eq '-X') { $i++; $method = [string]$Arguments[$i] }
        elseif ($arg -eq '--input') { $i++; $body = Get-Content -Raw -LiteralPath $Arguments[$i] | ConvertFrom-Json }
        elseif (-not $path -and $arg -notlike '-*') { $path = $arg }
    }
    $key = "$method $path"
    $global:GhMockCalls.Add([pscustomobject]@{ Method = $method; Path = $path; Body = $body; Key = $key })
    $route = $global:GhMockRoutes[$key]
    if ($null -eq $route) {
        $match = $global:GhMockPatterns | Where-Object { $key -match $_.Pattern } | Select-Object -First 1
        if ($match) { $route = $match.Response }
    }
    if ($route -is [scriptblock]) { $route = & $route $body }
    if ($null -eq $route) { $route = New-GhResult -Code 1 -Err "gh: unexpected call $key (HTTP 599)" }
    if ($route.Err) { Write-Error -Message $route.Err -ErrorAction Continue }
    $global:LASTEXITCODE = $route.Code
    if ($route.Out) { $route.Out }
}

# Runs a script in this session so mocks apply. Captures exit code, host
# output and the error text the script writes to stderr.
function Invoke-ScriptUnderTest {
    param([string]$Path, [hashtable]$Parameters = @{})
    $stderr = [IO.StringWriter]::new()
    $previous = [Console]::Error
    [Console]::SetError($stderr)
    try {
        $global:LASTEXITCODE = 0
        $output = & $Path @Parameters *>&1 | Out-String
        $code = $LASTEXITCODE
    }
    finally {
        [Console]::SetError($previous)
    }
    [pscustomobject]@{ ExitCode = $code; Output = $output; Error = $stderr.ToString() }
}

function Get-TreeSnapshot {
    param([string]$Root)
    Get-ChildItem -LiteralPath $Root -Recurse -Force -File | Sort-Object FullName | ForEach-Object {
        '{0}={1}' -f $_.FullName.Substring($Root.Length), (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash
    }
}
