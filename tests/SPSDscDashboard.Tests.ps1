<#
.SYNOPSIS
  Pester tests for scripts/dashboard/SPSDscDashboard.ps1 (DSC compliance dashboard).

.DESCRIPTION
  SPSDscDashboard.ps1 runs its action at the bottom of the file, so it cannot be dot-sourced:
  the functions are loaded from its AST and tested one by one, with the pull server mocked.
  The script itself is also run in a child process (the PowerShell host running the tests)
  against scripts/dashboard/samples/mock-data.json to check the generated HTML file, the
  settings validation and the error messages.

  Nothing here needs a pull server, a Scheduled Task or administrator rights. The -WhatIf runs
  of -Action Install / Uninstall are skipped unless the tests run elevated on Windows.

.NOTES
  Requires Pester 5.3 or later (BeforeDiscovery).
#>

#Requires -Version 5.1
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.3.0' }

BeforeDiscovery {
  $isWindowsHost = ($PSVersionTable.PSEdition -ne 'Core') -or [bool]$IsWindows
  $isWindowsElevated = $false
  if ($isWindowsHost) {
    try {
      $isWindowsElevated = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    }
    catch { $isWindowsElevated = $false }
  }
  $isCore = $PSVersionTable.PSEdition -eq 'Core'
}

BeforeAll {
  $repoRoot = Split-Path -Parent $PSScriptRoot
  $script:DashboardScript = Join-Path $repoRoot 'scripts/dashboard/SPSDscDashboard.ps1'
  $script:DashboardSettings = Join-Path $repoRoot 'scripts/dashboard/SPSDscDashboard.psd1'
  $script:MockData = Join-Path $repoRoot 'scripts/dashboard/samples/mock-data.json'
  $script:Work = Join-Path ([System.IO.Path]::GetTempPath()) ('SPSDscDashboardTests-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
  New-Item -ItemType Directory -Path $script:Work -Force | Out-Null
  $script:Dash = [string][char]0x2014

  # The functions of the script (everything above the actions), without running it.
  $parseErrors = $null
  $ast = [System.Management.Automation.Language.Parser]::ParseFile($script:DashboardScript, [ref]$null, [ref]$parseErrors)
  if ($parseErrors.Count -gt 0) { throw "SPSDscDashboard.ps1 does not parse: $($parseErrors[0].Message)" }
  $functionNames = 'Get-SettingValue', 'ConvertTo-HtmlText', 'ConvertFrom-DscStatusData', 'Format-DscTimestamp', 'Format-DscError',
  'Invoke-DscPullApi', 'Get-DscNodeData', 'ConvertTo-NodeCompliance', 'ConvertTo-DashboardHtml', 'Invoke-DashboardGenerate'
  $definitions = $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $false)
  foreach ($name in $functionNames) {
    $definition = $definitions | Where-Object { $_.Name -eq $name } | Select-Object -First 1
    if (-not $definition) { throw "Function $name not found in SPSDscDashboard.ps1" }
    Invoke-Expression $definition.Extent.Text
  }

  # A report as returned by the pull server: StatusData is an array holding one JSON string.
  function New-Report {
    param(
      [string] $Start,
      [string] $End,
      [string] $Status = 'Success',
      [string] $OperationType = 'Consistency',
      [object[]] $InDesiredState = @(),
      [object[]] $NotInDesiredState = @(),
      [string[]] $Errors = @(),
      [bool] $DoubleEncoded = $false,
      [bool] $NoStatusData = $false
    )
    $statusData = @{
      DurationInSeconds          = '12.5'
      ResourcesInDesiredState    = @($InDesiredState)
      ResourcesNotInDesiredState = @($NotInDesiredState)
    }
    $json = $statusData | ConvertTo-Json -Depth 6 -Compress
    if ($DoubleEncoded) { $json = $json | ConvertTo-Json -Compress }
    [pscustomobject]@{
      JobId                = [guid]::NewGuid().ToString()
      OperationType        = $OperationType
      Status               = $Status
      ConfigurationVersion = '2.0.0'
      StartTime            = $Start
      EndTime              = $End
      Errors               = @($Errors)
      StatusData           = if ($NoStatusData) { $null } else { @($json) }
    }
  }

  function New-Resource {
    param([string] $Id, [string] $ErrorText = '')
    [pscustomobject]@{
      ResourceId        = $Id
      ModuleName        = 'SharePointDsc'
      ModuleVersion     = '5.7.1'
      InDesiredState    = 'True'
      DurationInSeconds = '1.5'
      Error             = $ErrorText
    }
  }

  # Runs the dashboard script in a child process (same PowerShell host as the tests).
  function Invoke-DashboardScript {
    param([string] $SettingsText, [string[]] $Argument = @(), [string] $SettingsFile)
    if (-not $SettingsFile) {
      $SettingsFile = Join-Path $script:Work ('settings-' + [guid]::NewGuid().ToString('N').Substring(0, 8) + '.psd1')
      [System.IO.File]::WriteAllText($SettingsFile, $SettingsText, (New-Object System.Text.UTF8Encoding $true))
    }
    $hostPath = (Get-Process -Id $PID).Path
    $ErrorActionPreference = 'Continue'
    $lines = @(& $hostPath -NoProfile -ExecutionPolicy Bypass -File $script:DashboardScript -InputFile $SettingsFile @Argument 2>&1 | ForEach-Object { $_.ToString() })
    [pscustomobject]@{
      ExitCode = $LASTEXITCODE
      Output   = (($lines -join ' ') -replace '\s+', ' ')
    }
  }

  function ConvertTo-PsdLiteral {
    param([string] $Text)
    return "'" + $Text.Replace("'", "''") + "'"
  }
}

AfterAll {
  if ($script:Work -and (Test-Path -LiteralPath $script:Work)) {
    Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue
  }
}

Describe 'SPSDscDashboard helpers' {

  Context 'Get-SettingValue' {
    It 'returns the setting when it is set, the default otherwise' {
      Get-SettingValue 'value' 'default' | Should -Be 'value'
      Get-SettingValue $null 'default' | Should -Be 'default'
    }

    It 'keeps a falsy setting (0, empty string, $false) instead of the default' {
      Get-SettingValue 0 50 | Should -Be 0
      Get-SettingValue '' 'default' | Should -Be ''
      Get-SettingValue $false $true | Should -BeFalse
    }
  }

  Context 'ConvertTo-HtmlText' {
    It 'encodes the characters that could break the markup' {
      ConvertTo-HtmlText '<a href="x">&</a>' | Should -Be '&lt;a href=&quot;x&quot;&gt;&amp;&lt;/a&gt;'
    }

    It 'encodes the ampersand first, so nothing is encoded twice' {
      ConvertTo-HtmlText '&lt;' | Should -Be '&amp;lt;'
    }

    It 'returns an empty string for null' {
      ConvertTo-HtmlText $null | Should -Be ''
    }
  }

  Context 'Format-DscTimestamp' {
    It 'formats a report timestamp with the default and a custom format' {
      # The formatter uses the current culture: pin it so the calendar of the machine does not matter.
      $previous = [System.Threading.Thread]::CurrentThread.CurrentCulture
      try {
        [System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::InvariantCulture
        Format-DscTimestamp '2026-07-01T16:42:17' | Should -Be '2026-07-01 16:42'
        Format-DscTimestamp '2026-07-01T16:42:17' 'yyyy-MM-dd HH:mm:ss' | Should -Be '2026-07-01 16:42:17'
      }
      finally { [System.Threading.Thread]::CurrentThread.CurrentCulture = $previous }
    }

    It 'shows a dash for no value, the 1899 sentinel date, any pre-2000 date and garbage' {
      foreach ($value in $null, '1899-12-30T00:00:00', '1999-12-31T23:59:59', 'not a date') {
        Format-DscTimestamp $value | Should -Be $script:Dash
      }
    }
  }

  Context 'Format-DscError' {
    It 'extracts the message and the code of a JSON error entry, decoding the escapes' {
      $entry = '{"Locale":"en-US","ErrorCode":"11","ErrorMessage":"It\u0027s broken","ErrorSource":"DSCEngine"}'
      Format-DscError $entry | Should -Be "[11] It's broken"
    }

    It 'returns the message alone when the entry has no error code' {
      Format-DscError '{"ErrorMessage":"No code here"}' | Should -Be 'No code here'
    }

    It 'unescapes a plain text entry and returns a JSON entry without ErrorMessage as is' {
      Format-DscError 'plain \u0027text\u0027' | Should -Be "plain 'text'"
      Format-DscError '{"Other":1}' | Should -Be '{"Other":1}'
    }

    It 'returns an empty string for null and blank entries' {
      Format-DscError $null | Should -Be ''
      Format-DscError '   ' | Should -Be ''
    }
  }

  Context 'ConvertFrom-DscStatusData' {
    It 'parses an array holding one JSON string' {
      $json = '{"DurationInSeconds":"3.2","ResourcesInDesiredState":[]}'
      $parsed = ConvertFrom-DscStatusData -StatusData @($json)
      $parsed.DurationInSeconds | Should -Be '3.2'
    }

    It 'parses a doubly encoded JSON string' {
      $inner = '{"DurationInSeconds":"3.2"}'
      $parsed = ConvertFrom-DscStatusData -StatusData @(($inner | ConvertTo-Json -Compress))
      $parsed.DurationInSeconds | Should -Be '3.2'
    }

    It 'returns null for no data, and null with a warning for invalid JSON' {
      ConvertFrom-DscStatusData -StatusData $null | Should -BeNullOrEmpty
      $warnings = @()
      $result = ConvertFrom-DscStatusData -StatusData @('{not json') 3>&1 | ForEach-Object {
        if ($_ -is [System.Management.Automation.WarningRecord]) { $warnings += $_.Message } else { $_ }
      }
      $result | Should -BeNullOrEmpty
      ($warnings -join ' ') | Should -BeLike '*Unable to parse StatusData*'
    }
  }
}

Describe 'SPSDscDashboard ConvertTo-NodeCompliance' {

  It 'reports a node without any report as Unresponsive' {
    $node = [pscustomobject]@{ AgentId = 'AGENT-1'; NodeName = 'APP1'; ConfigurationNames = @('CfgAppSps') }
    $result = ConvertTo-NodeCompliance -Node $node -Reports @()
    $result.ComplianceState | Should -Be 'Unresponsive'
    $result.ReportCount | Should -Be 0
    $result.LastSeen | Should -BeNullOrEmpty
    $result.ConfigurationName | Should -Be 'CfgAppSps'
  }

  It 'ignores the LocalConfigurationManager reports' {
    $node = [pscustomobject]@{ AgentId = 'AGENT-1'; NodeName = 'APP1' }
    $report = New-Report -Start '2026-07-01T10:00:00' -End '2026-07-01T10:01:00' -OperationType 'LocalConfigurationManager' -InDesiredState (New-Resource 'R1')
    $result = ConvertTo-NodeCompliance -Node $node -Reports @($report)
    $result.ComplianceState | Should -Be 'Unresponsive'
    $result.ReportCount | Should -Be 0
  }

  It 'falls back to the agent id when the node has no name' {
    $node = [pscustomobject]@{ AgentId = 'AGENT-1' }
    (ConvertTo-NodeCompliance -Node $node -Reports @()).NodeName | Should -Be 'AGENT-1'
  }

  It 'reports Compliant when every resource is in the desired state' {
    $node = [pscustomobject]@{ AgentId = 'AGENT-1'; NodeName = 'APP1' }
    $report = New-Report -Start '2026-07-01T10:00:00' -End '2026-07-01T10:01:00' -InDesiredState (New-Resource 'R1'), (New-Resource 'R2'), (New-Resource 'R3')
    $result = ConvertTo-NodeCompliance -Node $node -Reports @($report)
    $result.ComplianceState | Should -Be 'Compliant'
    $result.ResourcesInDesired | Should -Be 3
    $result.ResourcesNotInDesired | Should -Be 0
    $result.TotalResources | Should -Be 3
    $result.DurationInSeconds | Should -Be '12.5'
    $result.ReportType | Should -Be 'Consistency'
    $result.ConfigurationVersion | Should -Be '2.0.0'
    $result.LastSeen | Should -Be '2026-07-01T10:01:00'
  }

  It 'reports NonCompliant when a resource drifted and tags it from the list it came from' {
    $node = [pscustomobject]@{ AgentId = 'AGENT-1'; NodeName = 'WFE1' }
    $report = New-Report -Start '2026-07-01T10:00:00' -End '2026-07-01T10:01:00' -InDesiredState (New-Resource 'R1') -NotInDesiredState (New-Resource 'R2')
    $result = ConvertTo-NodeCompliance -Node $node -Reports @($report)
    $result.ComplianceState | Should -Be 'NonCompliant'
    $result.ResourcesInDesired | Should -Be 1
    $result.ResourcesNotInDesired | Should -Be 1
    ($result.Resources | Where-Object { $_.ResourceId -eq 'R2' }).InDesiredState | Should -BeFalse
    ($result.Resources | Where-Object { $_.ResourceId -eq 'R1' }).InDesiredState | Should -BeTrue
  }

  It 'counts a resource present in both lists once, as drifted' {
    $node = [pscustomobject]@{ AgentId = 'AGENT-1'; NodeName = 'WFE1' }
    $report = New-Report -Start '2026-07-01T10:00:00' -End '2026-07-01T10:01:00' -InDesiredState (New-Resource 'R1') -NotInDesiredState (New-Resource 'R1')
    $result = ConvertTo-NodeCompliance -Node $node -Reports @($report)
    $result.TotalResources | Should -Be 1
    $result.ResourcesNotInDesired | Should -Be 1
    $result.ComplianceState | Should -Be 'NonCompliant'
  }

  It 'reports Failed on a Failure status, even when every resource is in the desired state' {
    $node = [pscustomobject]@{ AgentId = 'AGENT-1'; NodeName = 'SCH1' }
    $report = New-Report -Start '2026-07-01T10:00:00' -End '2026-07-01T10:01:00' -Status 'Failure' -InDesiredState (New-Resource 'R1')
    (ConvertTo-NodeCompliance -Node $node -Reports @($report)).ComplianceState | Should -Be 'Failed'
  }

  It 'reports Failed when the report carries errors, and formats them' {
    $node = [pscustomobject]@{ AgentId = 'AGENT-1'; NodeName = 'SCH1' }
    $entry = '{"ErrorCode":"11","ErrorMessage":"The search service is not online"}'
    $report = New-Report -Start '2026-07-01T10:00:00' -End '2026-07-01T10:01:00' -InDesiredState (New-Resource 'R1') -Errors $entry
    $result = ConvertTo-NodeCompliance -Node $node -Reports @($report)
    $result.ComplianceState | Should -Be 'Failed'
    @($result.Errors) | Should -Be @('[11] The search service is not online')
  }

  It 'reports Stale, not Compliant, when the report has no resource' {
    $node = [pscustomobject]@{ AgentId = 'AGENT-1'; NodeName = 'APP1' }
    $withEmptyLists = New-Report -Start '2026-07-01T10:00:00' -End '2026-07-01T10:01:00'
    $withoutStatusData = New-Report -Start '2026-07-01T10:00:00' -End '2026-07-01T10:01:00' -NoStatusData $true
    (ConvertTo-NodeCompliance -Node $node -Reports @($withEmptyLists)).ComplianceState | Should -Be 'Stale'
    (ConvertTo-NodeCompliance -Node $node -Reports @($withoutStatusData)).ComplianceState | Should -Be 'Stale'
  }

  It 'parses a doubly encoded StatusData' {
    $node = [pscustomobject]@{ AgentId = 'AGENT-1'; NodeName = 'APP1' }
    $report = New-Report -Start '2026-07-01T10:00:00' -End '2026-07-01T10:01:00' -InDesiredState (New-Resource 'R1') -DoubleEncoded $true
    (ConvertTo-NodeCompliance -Node $node -Reports @($report)).ComplianceState | Should -Be 'Compliant'
  }

  It 'selects the latest report by start time, whatever the order of the array' {
    $node = [pscustomobject]@{ AgentId = 'AGENT-1'; NodeName = 'APP1' }
    $older = New-Report -Start '2026-07-01T09:00:00' -End '2026-07-01T09:01:00' -Status 'Failure' -InDesiredState (New-Resource 'R1')
    $newer = New-Report -Start '2026-07-01T10:00:00' -End '2026-07-01T10:01:00' -InDesiredState (New-Resource 'R1')
    $result = ConvertTo-NodeCompliance -Node $node -Reports @($newer, $older)
    $result.ComplianceState | Should -Be 'Compliant'
    $result.ReportCount | Should -Be 2
    (ConvertTo-NodeCompliance -Node $node -Reports @($older, $newer)).ComplianceState | Should -Be 'Compliant'
  }

  It 'keeps the last completed report when a newer check is still in progress' {
    $node = [pscustomobject]@{ AgentId = 'AGENT-1'; NodeName = 'APP1' }
    $completed = New-Report -Start '2026-07-01T09:00:00' -End '2026-07-01T09:01:00' -InDesiredState (New-Resource 'R1')
    $inProgress = New-Report -Start '2026-07-01T10:00:00' -End '1899-12-30T00:00:00' -Status ''
    $result = ConvertTo-NodeCompliance -Node $node -Reports @($inProgress, $completed)
    $result.ComplianceState | Should -Be 'Compliant'
    $result.LastSeen | Should -Be '2026-07-01T09:01:00'
  }

  It 'falls back to the in-progress report when no completed report exists' {
    $node = [pscustomobject]@{ AgentId = 'AGENT-1'; NodeName = 'APP1' }
    $inProgress = New-Report -Start '2026-07-01T10:00:00' -End '1899-12-30T00:00:00' -Status ''
    $result = ConvertTo-NodeCompliance -Node $node -Reports @($inProgress)
    $result.ComplianceState | Should -Be 'Stale'
    $result.ReportCount | Should -Be 1
  }

  It 'gives every state of samples/mock-data.json its expected compliance' {
    $mock = Get-Content -LiteralPath $script:MockData -Raw | ConvertFrom-Json
    $expected = @{ APP1 = 'Compliant'; WFE1 = 'NonCompliant'; SCH1 = 'Failed'; OOS1 = 'Compliant'; SQL1 = 'Unresponsive' }
    $states = @{}
    foreach ($node in $mock.Nodes) {
      $agentId = $node.AgentId
      $states[$node.NodeName] = ConvertTo-NodeCompliance -Node $node -Reports @($mock.Reports.$agentId)
    }
    foreach ($name in $expected.Keys) {
      $states[$name].ComplianceState | Should -Be $expected[$name] -Because "$name of the mock data"
    }
    $states['APP1'].TotalResources | Should -Be 3
    $states['WFE1'].ResourcesNotInDesired | Should -Be 1
    @($states['SCH1'].Errors).Count | Should -Be 1
  }
}

Describe 'SPSDscDashboard ConvertTo-DashboardHtml' {

  BeforeAll {
    function New-ComplianceNode {
      param([string] $Name, [string] $State, [int] $In = 1, [int] $Not = 0, [string[]] $Errors = @(), [object[]] $Resources = @())
      [pscustomobject]@{
        NodeName              = $Name
        AgentId               = 'AGENT-' + $Name
        ConfigurationName     = 'CfgAppSps'
        ConfigurationVersion  = '2.0.0'
        ComplianceState       = $State
        LastSeen              = '2026-07-01T10:01:00'
        ResourcesInDesired    = $In
        ResourcesNotInDesired = $Not
        TotalResources        = $In + $Not
        DurationInSeconds     = '12.5'
        Errors                = $Errors
        Resources             = $Resources
        ReportCount           = 1
        ReportType            = 'Consistency'
      }
    }
  }

  It 'counts the nodes by state and computes the compliant percentage' {
    $nodes = @(
      New-ComplianceNode 'APP1' 'Compliant'
      New-ComplianceNode 'APP2' 'Compliant'
      New-ComplianceNode 'WFE1' 'NonCompliant' -In 1 -Not 1
      New-ComplianceNode 'SCH1' 'Failed'
    )
    $html = ConvertTo-DashboardHtml -Nodes $nodes -Heading 'Farm' -KitVersion ''
    $html | Should -Match '<div class="pct">50%</div>'
    $html | Should -Match 'Compliant<span class="n">2</span>'
    $html | Should -Match 'Non-Compliant<span class="n">1</span>'
    $html | Should -Match 'Failed<span class="n">1</span>'
    $html | Should -Match '4 node\(s\)'
  }

  It 'lists the failed nodes first, then the drifted ones, the compliant nodes last' {
    $nodes = @(
      New-ComplianceNode 'AAA-OK' 'Compliant'
      New-ComplianceNode 'BBB-DRIFT' 'NonCompliant' -In 1 -Not 1
      New-ComplianceNode 'CCC-FAIL' 'Failed'
    )
    $html = ConvertTo-DashboardHtml -Nodes $nodes -Heading 'Farm' -KitVersion ''
    $failed = $html.IndexOf('>CCC-FAIL</a>')
    $drift = $html.IndexOf('>BBB-DRIFT</a>')
    $ok = $html.IndexOf('>AAA-OK</a>')
    $failed | Should -BeGreaterThan -1
    $failed | Should -BeLessThan $drift
    $drift | Should -BeLessThan $ok
  }

  It 'shows the drift ratio of a reporting node and a dash for an unresponsive one' {
    $nodes = @(
      New-ComplianceNode 'WFE1' 'NonCompliant' -In 3 -Not 1
      New-ComplianceNode 'SQL1' 'Unresponsive' -In 0 -Not 0
    )
    $html = ConvertTo-DashboardHtml -Nodes $nodes -Heading 'Farm' -KitVersion ''
    $html | Should -Match '<td>1 / 4</td>'
    $html | Should -Not -Match '0 / 0'
    $html | Should -Match ('<td>' + $script:Dash + '</td>')
  }

  It 'encodes the heading, the node data, the errors and the resource errors' {
    $resource = [pscustomobject]@{ ResourceId = '[R]<img src=x onerror=alert(2)>'; ModuleName = 'M'; ModuleVersion = '1'; InDesiredState = $false; DurationInSeconds = '1'; Error = '<script>alert(3)</script>' }
    $nodes = @(New-ComplianceNode '<script>alert(1)</script>' 'Failed' -Errors @('<b>boom</b>') -Resources @($resource))
    $html = ConvertTo-DashboardHtml -Nodes $nodes -Heading '<i>Heading</i>' -KitVersion '<k>'
    $html | Should -Not -Match 'alert\(1\)</script>'
    $html | Should -Not -Match '<img src=x'
    $html | Should -Not -Match '<script>alert\(3\)'
    $html | Should -Not -Match '<b>boom</b>'
    $html | Should -Not -Match '<i>Heading</i>'
    $html | Should -Not -Match '<k>'
    $html | Should -Match '&lt;script&gt;alert\(1\)&lt;/script&gt;'
    $html | Should -Match '&lt;b&gt;boom&lt;/b&gt;'
    $html | Should -Match '<title>&lt;i&gt;Heading&lt;/i&gt;</title>'
  }

  It 'shows the kit version only when there is one' {
    $nodes = @(New-ComplianceNode 'APP1' 'Compliant')
    ConvertTo-DashboardHtml -Nodes $nodes -Heading 'Farm' -KitVersion '1.2.3' | Should -Match 'node\(s\) \u00B7 SPSConfigKit 1\.2\.3'
    ConvertTo-DashboardHtml -Nodes $nodes -Heading 'Farm' -KitVersion '' | Should -Not -Match 'node\(s\) \u00B7 SPSConfigKit'
  }

  It 'renders an explicit note, and 0%, when the pull server has no node' {
    $html = ConvertTo-DashboardHtml -Nodes @() -Heading 'Farm' -KitVersion ''
    $html | Should -Match 'No registered nodes returned by the pull server\.'
    $html | Should -Match '<div class="pct">0%</div>'
  }

  It 'labels a Stale node, counts it as Other and shows a dash instead of the drift ratio' {
    $nodes = @(New-ComplianceNode 'STALE1' 'Stale' -In 0 -Not 0)
    $html = ConvertTo-DashboardHtml -Nodes $nodes -Heading 'Farm' -KitVersion ''
    $html | Should -Match 'Stale / No data'
    $html | Should -Match 'Other<span class="n">1</span>'
    $html | Should -Not -Match '0 / 0'
  }

  It 'lists the drifted resources before the resources in the desired state in the node detail' {
    $inState = [pscustomobject]@{ ResourceId = 'A-IN-STATE'; ModuleName = 'M'; ModuleVersion = '1'; InDesiredState = $true; DurationInSeconds = '1'; Error = '' }
    $drifted = [pscustomobject]@{ ResourceId = 'Z-DRIFTED'; ModuleName = 'M'; ModuleVersion = '1'; InDesiredState = $false; DurationInSeconds = '1'; Error = '' }
    $nodes = @(New-ComplianceNode 'WFE1' 'NonCompliant' -In 1 -Not 1 -Resources @($inState, $drifted))
    $html = ConvertTo-DashboardHtml -Nodes $nodes -Heading 'Farm' -KitVersion ''
    $html.IndexOf('Z-DRIFTED') | Should -BeGreaterThan -1
    $html.IndexOf('Z-DRIFTED') | Should -BeLessThan $html.IndexOf('A-IN-STATE')
  }

  It 'is self-contained: no external script, stylesheet, import or remote URL' {
    $nodes = @(New-ComplianceNode 'APP1' 'Compliant')
    $html = ConvertTo-DashboardHtml -Nodes $nodes -Heading 'Farm' -KitVersion ''
    $html | Should -Not -Match '<script[^>]+src='
    $html | Should -Not -Match '<link\s'
    $html | Should -Not -Match '@import'
    $html | Should -Not -Match '(src|href)="https?:'
    $html | Should -Not -Match 'url\(\s*["'']?https?:'
  }
}

Describe 'SPSDscDashboard Get-DscNodeData' {

  BeforeAll {
    $script:ApiCalls = @()
    $script:FailingAgent = ''
    $script:ManifestFolder = Join-Path $script:Work 'manifest'
    New-Item -ItemType Directory -Path $script:ManifestFolder -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $script:ManifestFolder 'APP1.json') -Value '{"AgentId":"AGENT-APP1","NodeName":"APP1"}'
    Set-Content -LiteralPath (Join-Path $script:ManifestFolder 'WFE1.json') -Value '{"AgentId":"AGENT-WFE1","NodeName":"WFE1"}'
    Set-Content -LiteralPath (Join-Path $script:ManifestFolder 'BROKEN.json') -Value '{not json'
    Set-Content -LiteralPath (Join-Path $script:ManifestFolder 'NOAGENT.json') -Value '{"NodeName":"NOAGENT"}'
    Set-Content -LiteralPath (Join-Path $script:ManifestFolder 'readme.txt') -Value 'not a manifest entry'
    $script:EmptyFolder = Join-Path $script:Work 'empty'
    New-Item -ItemType Directory -Path $script:EmptyFolder -Force | Out-Null

    function Read-NodeData {
      $result = [pscustomobject]@{ Data = $null; Warnings = @() }
      $warnings = @()
      $result.Data = Get-DscNodeData 3>&1 6>$null | ForEach-Object {
        if ($_ -is [System.Management.Automation.WarningRecord]) { $warnings += $_.Message } else { $_ }
      }
      $result.Warnings = $warnings
      return $result
    }
  }

  BeforeEach {
    $script:ApiCalls = @()
    $script:FailingAgent = ''
    Mock Invoke-DscPullApi {
      $script:ApiCalls += $Uri
      if ($script:FailingAgent -and $Uri -like "*$($script:FailingAgent)*") { throw 'pull server unreachable' }
      [pscustomobject]@{
        value = @(
          [pscustomobject]@{ StartTime = '2026-07-01T08:00:00'; Status = 'Success' }
          [pscustomobject]@{ StartTime = '2026-07-01T10:00:00'; Status = 'Success' }
          [pscustomobject]@{ StartTime = '2026-07-01T09:00:00'; Status = 'Success' }
        )
      }
    }
    $MockDataPath = $null
    $NodeManifestPath = $script:ManifestFolder
    $PullServerUrl = 'https://pull.test/PSDSCPullServer.svc/'
    $MaxReportsPerNode = 2
  }

  It 'returns the mock file as is when MockDataPath is set, without calling the pull server' {
    $MockDataPath = $script:MockData
    $data = (Read-NodeData).Data
    @($data.Nodes).Count | Should -Be 5
    $script:ApiCalls.Count | Should -Be 0
  }

  It 'fails on a missing MockDataPath, an unset or missing NodeManifestPath' {
    $MockDataPath = Join-Path $script:Work 'missing.json'
    { Get-DscNodeData } | Should -Throw 'MockDataPath not found*'
    $MockDataPath = $null
    $NodeManifestPath = $null
    { Get-DscNodeData } | Should -Throw 'Provide -NodeManifestPath*'
    $NodeManifestPath = Join-Path $script:Work 'missing-folder'
    { Get-DscNodeData } | Should -Throw 'NodeManifestPath not found*'
  }

  It 'warns when the manifest folder has no entry' {
    $NodeManifestPath = $script:EmptyFolder
    $result = Read-NodeData
    @($result.Data.Nodes).Count | Should -Be 0
    ($result.Warnings -join ' ') | Should -BeLike '*No node manifest entries*'
  }

  It 'reads one node per valid manifest entry, skipping unreadable files and entries without AgentId' {
    $result = Read-NodeData
    @($result.Data.Nodes | ForEach-Object { $_.NodeName } | Sort-Object) | Should -Be @('APP1', 'WFE1')
    ($result.Warnings -join ' ') | Should -BeLike "*Skipping unreadable manifest 'BROKEN.json'*"
  }

  It 'queries the keyed Reports endpoint of each node, without a double slash' {
    [void](Read-NodeData)
    @($script:ApiCalls | Sort-Object) | Should -Be @(
      "https://pull.test/PSDSCPullServer.svc/Nodes(AgentId='AGENT-APP1')/Reports"
      "https://pull.test/PSDSCPullServer.svc/Nodes(AgentId='AGENT-WFE1')/Reports"
    )
  }

  It 'keeps the newest reports of each node, up to MaxReportsPerNode' {
    $data = (Read-NodeData).Data
    $reports = @($data.Reports['AGENT-APP1'])
    $reports.Count | Should -Be 2
    @($reports | ForEach-Object { $_.StartTime }) | Should -Be @('2026-07-01T10:00:00', '2026-07-01T09:00:00')
  }

  It 'keeps the node with no report, and warns, when the pull server fails for it' {
    $script:FailingAgent = 'AGENT-WFE1'
    $result = Read-NodeData
    @($result.Data.Nodes).Count | Should -Be 2
    @($result.Data.Reports['AGENT-WFE1']).Count | Should -Be 0
    @($result.Data.Reports['AGENT-APP1']).Count | Should -Be 2
    ($result.Warnings -join ' ') | Should -BeLike '*No reports for node WFE1*pull server unreachable*'
  }
}

Describe 'SPSDscDashboard Invoke-DscPullApi' {

  BeforeEach {
    Mock Invoke-WebRequest { [pscustomobject]@{ Content = '{"value":[{"Status":"Success"}]}' } }
    $SkipCertificateCheck = $false
  }

  It 'calls the OData service with the JSON and protocol headers and parses the answer' {
    $answer = Invoke-DscPullApi -Uri 'https://pull.test/PSDSCPullServer.svc/Nodes'
    $answer.value[0].Status | Should -Be 'Success'
    Should -Invoke Invoke-WebRequest -Times 1 -Exactly -ParameterFilter {
      $Uri -eq 'https://pull.test/PSDSCPullServer.svc/Nodes' -and $Method -eq 'Get' -and
      $Headers.Accept -eq 'application/json' -and $Headers.ProtocolVersion -eq '2.0' -and
      $PesterBoundParameters.UseBasicParsing -eq $true -and -not $PesterBoundParameters.ContainsKey('SkipCertificateCheck')
    }
  }

  It 'passes -SkipCertificateCheck to Invoke-WebRequest on PowerShell 7' -Skip:(-not $isCore) {
    $SkipCertificateCheck = $true
    [void](Invoke-DscPullApi -Uri 'https://pull.test/PSDSCPullServer.svc/Nodes')
    Should -Invoke Invoke-WebRequest -Times 1 -Exactly -ParameterFilter { $PesterBoundParameters.SkipCertificateCheck -eq $true }
  }
}

Describe 'SPSDscDashboard Invoke-DashboardGenerate' {

  It 'builds the page from live data, where the reports are a hashtable keyed by agent id' {
    $script:LiveData = [pscustomobject]@{
      Nodes   = @([pscustomobject]@{ AgentId = 'AGENT-LIVE1'; NodeName = 'LIVE1'; ConfigurationNames = @('CfgAppSps') })
      Reports = @{ 'AGENT-LIVE1' = @(New-Report -Start '2026-07-01T10:00:00' -End '2026-07-01T10:01:00' -InDesiredState (New-Resource 'R1')) }
    }
    Mock Get-DscNodeData { $script:LiveData }
    $OutputPath = Join-Path $script:Work 'Live.html'
    $Title = 'Live farm'
    $KitVersion = ''
    Invoke-DashboardGenerate 6>$null
    $html = [System.IO.File]::ReadAllText($OutputPath)
    $html | Should -Match '>LIVE1</a>'
    $html | Should -Match 'Compliant<span class="n">1</span>'
  }
}

Describe 'SPSDscDashboard shipped settings file' {

  BeforeAll {
    $script:Settings = Import-PowerShellDataFile -LiteralPath $script:DashboardSettings
    $script:ScriptText = Get-Content -LiteralPath $script:DashboardScript -Raw
  }

  It 'loads and declares every documented setting' {
    foreach ($key in 'PullServerUrl', 'NodeManifestPath', 'NodeManifestShare', 'OutputPath', 'Title', 'KitVersion', 'MaxReportsPerNode', 'SkipCertificateCheck', 'MockDataPath', 'Schedule') {
      $script:Settings.ContainsKey($key) | Should -BeTrue -Because "$key is a setting of SPSDscDashboard.psd1"
    }
    foreach ($key in 'IntervalMinutes', 'TaskName', 'TaskPath', 'RunAfterInstall') {
      $script:Settings.Schedule.ContainsKey($key) | Should -BeTrue -Because "Schedule.$key is a setting of SPSDscDashboard.psd1"
    }
    foreach ($key in 'ShareName', 'ChangeAccess') {
      $script:Settings.NodeManifestShare.ContainsKey($key) | Should -BeTrue -Because "NodeManifestShare.$key is a setting of SPSDscDashboard.psd1"
    }
  }

  It 'is read key for key by the script (no setting the script ignores, none it expects but the file lacks)' {
    $read = @([regex]::Matches($script:ScriptText, '\$settings\.(\w+)') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
    @($script:Settings.Keys | Sort-Object) | Should -Be $read
    $readSchedule = @([regex]::Matches($script:ScriptText, '\$schedule\.(\w+)') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
    @($script:Settings.Schedule.Keys | Sort-Object) | Should -Be $readSchedule
    $readShare = @([regex]::Matches($script:ScriptText, '\$NodeManifestShare\.(\w+)') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
    @($script:Settings.NodeManifestShare.Keys | Sort-Object) | Should -Be $readShare
  }

  It 'ships a valid refresh interval, a version and no offline mock data' {
    $script:Settings.Schedule.IntervalMinutes | Should -BeGreaterOrEqual 30
    $script:Settings.KitVersion | Should -Match '^\d+\.\d+\.\d+$'
    $script:Settings.MockDataPath | Should -BeNullOrEmpty
  }

  It 'has mock data holding a report list for every node' {
    $mock = Get-Content -LiteralPath $script:MockData -Raw | ConvertFrom-Json
    foreach ($node in $mock.Nodes) {
      $mock.Reports.PSObject.Properties.Name | Should -Contain $node.AgentId -Because "$($node.NodeName) must have an entry in Reports"
    }
  }
}

Describe 'SPSDscDashboard script run' {

  It 'generates the HTML file from the mock data with the shipped settings, as UTF-8 with BOM' {
    $output = Join-Path $script:Work 'Dashboard.html'
    $text = Get-Content -LiteralPath $script:DashboardSettings -Raw
    $patched = $text -replace '(?m)^(\s*MockDataPath\s*=\s*)\$null', ('${1}' + (ConvertTo-PsdLiteral $script:MockData))
    $patched = $patched -replace "(?m)^(\s*OutputPath\s*=\s*)'[^']*'", ('${1}' + (ConvertTo-PsdLiteral $output))
    $patched | Should -Not -Be $text
    $run = Invoke-DashboardScript -SettingsText $patched
    $run.ExitCode | Should -Be 0 -Because $run.Output
    $run.Output | Should -BeLike '*Dashboard written*(5 node(s))*'
    $bytes = [System.IO.File]::ReadAllBytes($output)
    @($bytes[0], $bytes[1], $bytes[2]) | Should -Be @(0xEF, 0xBB, 0xBF)
    $html = [System.IO.File]::ReadAllText($output)
    foreach ($name in 'APP1', 'WFE1', 'SCH1', 'OOS1', 'SQL1') {
      $html | Should -Match ">$name</a>"
    }
    $html | Should -Match 'Compliant<span class="n">2</span>'
    $html | Should -Match 'Non-Compliant<span class="n">1</span>'
    $html | Should -Match 'Failed<span class="n">1</span>'
    $html | Should -Match 'Other<span class="n">1</span>'
    $html | Should -Match 'SPSConfigKit \d+\.\d+\.\d+'
  }

  It 'writes the title of the settings file, encoded' {
    $output = Join-Path $script:Work 'Title.html'
    $settings = "@{ MockDataPath = $(ConvertTo-PsdLiteral $script:MockData); OutputPath = $(ConvertTo-PsdLiteral $output); Title = 'Farm <1> & co' }"
    $run = Invoke-DashboardScript -SettingsText $settings
    $run.ExitCode | Should -Be 0 -Because $run.Output
    [System.IO.File]::ReadAllText($output) | Should -Match '<title>Farm &lt;1&gt; &amp; co</title>'
  }

  It 'refuses a refresh interval under 30 minutes and accepts 30' {
    $output = Join-Path $script:Work 'Interval.html'
    $settings = "@{ MockDataPath = $(ConvertTo-PsdLiteral $script:MockData); OutputPath = $(ConvertTo-PsdLiteral $output); Schedule = @{ IntervalMinutes = __MINUTES__ } }"
    $run = Invoke-DashboardScript -SettingsText $settings.Replace('__MINUTES__', '29')
    $run.ExitCode | Should -Not -Be 0
    $run.Output | Should -BeLike '*Schedule.IntervalMinutes is 29; the minimum is 30*'
    (Invoke-DashboardScript -SettingsText $settings.Replace('__MINUTES__', '30')).ExitCode | Should -Be 0
  }

  It 'fails with a clear message when the settings file is missing' {
    $run = Invoke-DashboardScript -SettingsFile 'no-such-settings.psd1'
    $run.ExitCode | Should -Not -Be 0
    $run.Output | Should -BeLike '*Settings file not found at*no-such-settings.psd1*'
  }

  It 'fails with a clear message when the mock data file is missing' {
    $settings = "@{ MockDataPath = $(ConvertTo-PsdLiteral (Join-Path $script:Work 'no-such-mock.json')) }"
    $run = Invoke-DashboardScript -SettingsText $settings
    $run.ExitCode | Should -Not -Be 0
    $run.Output | Should -BeLike '*MockDataPath not found*'
  }

  It 'asks for a node manifest or mock data when none is configured' {
    $run = Invoke-DashboardScript -SettingsText '@{ OutputPath = ''x.html'' }'
    $run.ExitCode | Should -Not -Be 0
    $run.Output | Should -BeLike '*Provide -NodeManifestPath*'
  }

  It 'rejects an unknown action' {
    $run = Invoke-DashboardScript -SettingsText '@{ }' -Argument '-Action', 'Bogus'
    $run.ExitCode | Should -Not -Be 0
    # Windows PowerShell 5.1 wraps the lines of a redirected error at the console width.
    $run.Output.Replace(' ', '') | Should -BeLike '*Bogus*'
  }

  It 'refuses Install and Uninstall outside an elevated Windows session' -Skip:$isWindowsElevated {
    foreach ($action in 'Install', 'Uninstall') {
      $run = Invoke-DashboardScript -SettingsText '@{ }' -Argument '-Action', $action
      $run.ExitCode | Should -Not -Be 0 -Because "-Action $action needs an elevated Windows session"
      $run.Output | Should -Match 'elevated|Principal|not supported' -Because 'it must stop on the elevation check, not on another error'
    }
  }

  Context 'Scheduled Task, elevated Windows session' -Skip:(-not $isWindowsElevated) {
    BeforeAll {
      # A UNC manifest path keeps Install from creating a folder or an SMB share.
      $script:TaskName = 'SPSConfigKit-DashboardTest-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
      $script:TaskSettings = "@{ NodeManifestPath = '\\localhost\NoSuchManifest'; Schedule = @{ TaskName = '$($script:TaskName)'; TaskPath = '\SPSConfigKitTests\'; RunAfterInstall = `$false } }"
    }

    AfterAll {
      # Safety net: a regression of -WhatIf must not leave a repeating task on the machine.
      Unregister-ScheduledTask -TaskName $script:TaskName -TaskPath '\SPSConfigKitTests\' -Confirm:$false -ErrorAction SilentlyContinue
    }

    It 'registers nothing on Install -WhatIf' {
      $run = Invoke-DashboardScript -SettingsText $script:TaskSettings -Argument '-Action', 'Install', '-WhatIf'
      $run.ExitCode | Should -Be 0 -Because $run.Output
      $run.Output | Should -BeLike "*Registering scheduled task*$($script:TaskName)*" -Because 'the registration must be reached, and stopped by -WhatIf'
      # An unfiltered, error-stopping lookup: a failing scheduler query must not look like an absent task.
      @(Get-ScheduledTask -ErrorAction Stop | Where-Object { $_.TaskName -eq $script:TaskName }).Count | Should -Be 0
    }

    It 'has nothing to remove on Uninstall when the task does not exist' {
      $run = Invoke-DashboardScript -SettingsText $script:TaskSettings -Argument '-Action', 'Uninstall'
      $run.ExitCode | Should -Be 0 -Because $run.Output
      $run.Output | Should -BeLike '*not found. Nothing to do*'
    }
  }
}
