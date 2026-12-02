<#
.SYNOPSIS
  Compiles scripts/sql/CfgAppSql.ps1 with dummy secrets and certificates and asserts on the MOF.

.NOTES
  Skipped outside an elevated Windows PowerShell 5.1 with the DSC modules installed.
  Details: wiki/Release-Process.md ("The CfgAppSql compilation test").
#>

BeforeDiscovery {
  $repoRoot = Split-Path -Parent $PSScriptRoot
  $scriptText = Get-Content -LiteralPath (Join-Path $repoRoot 'scripts/sql/CfgAppSql.ps1') -Raw
  $requiredModules = @([regex]::Matches($scriptText, '(?m)^\s*Import-DscResource\s+-ModuleName\s+(?<n>\S+)\s+-ModuleVersion\s+(?<v>\S+)') |
      ForEach-Object { [pscustomobject]@{ Name = $_.Groups['n'].Value; Version = [version]$_.Groups['v'].Value } })

  $skipCompile = $null
  if ($PSVersionTable.PSEdition -ne 'Desktop') {
    $skipCompile = 'DSC configurations are compiled with Windows PowerShell 5.1 only'
  }
  elseif (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    $skipCompile = 'CfgAppSql.ps1 requires an elevated session (#Requires -RunAsAdministrator)'
  }
  elseif ($requiredModules.Count -eq 0) {
    $skipCompile = 'no Import-DscResource line found in CfgAppSql.ps1'
  }
  else {
    $missing = @($requiredModules | Where-Object {
        $wanted = $_
        -not (Get-Module -ListAvailable -Name $wanted.Name | Where-Object { $_.Version -eq $wanted.Version })
      } | ForEach-Object { '{0} {1}' -f $_.Name, $_.Version })
    if ($missing.Count -gt 0) {
      $skipCompile = 'missing DSC modules: ' + ($missing -join ', ')
    }
  }
}

if ($skipCompile) { Write-Warning "Skipping CfgAppSql compilation tests: $skipCompile" }

# Nothing runs outside this Describe, so a skipped run never creates certificates or files.
Describe 'CfgAppSql compilation' -Tag 'Compile' -Skip:($null -ne $skipCompile) {

  BeforeAll {
    $script:RepoRoot = Split-Path -Parent $PSScriptRoot
    $script:ConfigScript = Join-Path $script:RepoRoot 'scripts/sql/CfgAppSql.ps1'
    $script:ConfigData = Join-Path $script:RepoRoot 'scripts/sql/CfgAppSql.psd1'
    $script:Work = Join-Path ([System.IO.Path]::GetTempPath()) ('CfgAppSql-compile-' + [guid]::NewGuid().ToString('N'))
    $script:Share = Join-Path $script:Work 'share'
    $script:Certificates = @()
    New-Item -ItemType Directory -Path $script:Share -Force | Out-Null

    # Same certificate type as scripts/init/Initialize-DscEncryption.ps1, kept in the user store.
    $docCert = New-SelfSignedCertificate -Type DocumentEncryptionCertLegacyCsp -Subject 'CN=SPSConfigKit CI DSC Encryption' `
      -HashAlgorithm SHA256 -NotAfter (Get-Date).AddDays(2) -CertStoreLocation Cert:\CurrentUser\My
    $script:Certificates += $docCert
    $script:DscCerPath = Join-Path $script:Work 'DscEncryption.cer'
    Export-Certificate -Cert $docCert -FilePath $script:DscCerPath | Out-Null
    $script:DscThumbprint = $docCert.Thumbprint

    # Only the public .cer is read at compile time.
    $sqlCert = New-SelfSignedCertificate -DnsName 'sql1.contoso.local' -NotAfter (Get-Date).AddDays(2) -CertStoreLocation Cert:\CurrentUser\My
    $script:Certificates += $sqlCert
    $script:SqlThumbprint = $sqlCert.Thumbprint
    Export-Certificate -Cert $sqlCert -FilePath (Join-Path $script:Share 'SQLServer.cer') | Out-Null

    # Dummy secrets (UserNames match CfgAppSql.psd1).
    $accounts = @(
      @{ Name = 'ADSETUP'; UserName = 'CONTOSO\svcadsetup' }
      @{ Name = 'SETUP'; UserName = 'CONTOSO\svcspssetup' }
      @{ Name = 'SQLSERVER'; UserName = 'CONTOSO\svcsqlserver' }
      @{ Name = 'FARM'; UserName = 'CONTOSO\svcspsfarm' }
      @{ Name = 'SQLServerCert'; UserName = 'SQLServerCert' }
    )
    $script:DummyPasswords = @()
    $secretsText = "@{`r`n  serviceAccounts = @(`r`n"
    foreach ($account in $accounts) {
      $password = 'Dummy-' + [guid]::NewGuid().ToString('N')
      $script:DummyPasswords += $password
      $secretsText += "    @{ Name = '$($account.Name)'; UserName = '$($account.UserName)'; Password = '$password' }`r`n"
    }
    $secretsText += "  )`r`n}`r`n"
    $script:SecretsPath = Join-Path $script:Work 'Secrets.psd1'
    [System.IO.File]::WriteAllText($script:SecretsPath, $secretsText, (New-Object System.Text.UTF8Encoding $true))

    # {G1} = first capture group in the replacement (avoids '$' escaping issues).
    function script:Edit-Text {
      param([string] $Text, [string] $Pattern, [string] $Replacement)
      if ($Text -notmatch $Pattern) { throw "Pattern not found in CfgAppSql.psd1 (did the shipped file change?): $Pattern" }
      $evaluator = [System.Text.RegularExpressions.MatchEvaluator] { param($m) $Replacement.Replace('{G1}', $m.Groups[1].Value) }
      return [regex]::Replace($Text, $Pattern, $evaluator, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    }

    # Builds a patched copy of CfgAppSql.psd1 and returns its path.
    function script:New-ConfigFile {
      param([string] $Name, [bool] $Maintenance, [bool] $ExampleSchedules)
      $text = (Get-Content -LiteralPath $script:ConfigData -Raw) -replace "`r`n", "`n"
      $cerLiteral = $script:DscCerPath.Replace("'", "''")
      $shareLiteral = $script:Share.Replace("'", "''")
      $systemDriveLetter = $env:SystemDrive.Substring(0, 1)

      # Always encrypt with the test certificate, whatever Initialize-DscEncryption.ps1 already wrote.
      $text = $text -replace '(?m)^[ \t]*(CertificateFile|Thumbprint)[ \t]*=.*\n', ''
      $text = script:Edit-Text $text '(?m)^([ \t]*)PSDscAllowPlainTextPassword[ \t]*=[ \t]*\$(True|False)[ \t]*$' (
        "{G1}PSDscAllowPlainTextPassword = `$false`r`n{G1}CertificateFile = '$cerLiteral'`r`n{G1}Thumbprint = '$($script:DscThumbprint)'")
      $text = script:Edit-Text $text "(?m)^([ \t]*SourcePath[ \t]*=[ \t]*)'\\\\PULL\\Softwarepackages'" "{G1}'$shareLiteral'"
      # Join-Path throws on a missing drive (no F:/G: on the runner).
      $text = script:Edit-Text $text "Letter = '[FG]'" "Letter = '$systemDriveLetter'"
      if ($Maintenance) {
        $text = script:Edit-Text $text '(?m)^([ \t]*InstallMaintenanceSolution[ \t]*=[ \t]*)\$false' '{G1}$true'
      }
      if ($ExampleSchedules) {
        # Uncomment the Schedules example and drop the empty default.
        $inExample = $false
        $found = $false
        $out = foreach ($line in ($text -split "`r?`n")) {
          if ($line -match '^\s*#\s*Schedules\s*=\s*@\(\s*$') { $inExample = $true; $found = $true }
          if ($inExample) {
            $closes = $line -match '^\s*#\s*\)\s*$'
            $line -replace '^(\s*)#\s?', '$1'
            if ($closes) { $inExample = $false }
          }
          elseif ($line -notmatch '^\s*Schedules\s*=\s*@\(\)\s*$') {
            $line
          }
        }
        if (-not $found) { throw 'The commented Schedules example was not found in CfgAppSql.psd1.' }
        if ($inExample) { throw 'The closing "# )" of the commented Schedules example was not found in CfgAppSql.psd1.' }
        $text = $out -join "`r`n"
      }
      $path = Join-Path $script:Work ($Name + '.psd1')
      [System.IO.File]::WriteAllText($path, $text, (New-Object System.Text.UTF8Encoding $true))
      return $path
    }

    # Compiles the configuration and returns the folder holding the MOF.
    function script:Invoke-SqlCompile {
      param([string] $Name, [bool] $Maintenance, [bool] $ExampleSchedules)
      $configFile = script:New-ConfigFile -Name $Name -Maintenance $Maintenance -ExampleSchedules $ExampleSchedules
      $outputPath = Join-Path $script:Work ('MOF-' + $Name)
      & $script:ConfigScript -inputFile $configFile -secretsFile $script:SecretsPath -OutputPath $outputPath | Out-Null
      return $outputPath
    }

    # Returns one object per DSC resource instance of a MOF: Id ([Type]Name) and DependsOn.
    function script:Get-MofResource {
      param([string] $Path)
      $text = Get-Content -LiteralPath $Path -Raw
      foreach ($block in @($text -split '(?m)^instance of ' | Select-Object -Skip 1)) {
        if ($block -notmatch 'ResourceID\s*=\s*"(?<id>[^"]+)"') { continue }
        $id = $Matches['id']
        $dependsOn = @()
        if ($block -match '(?s)DependsOn\s*=\s*\{(?<list>.*?)\}\s*;') {
          $dependsOn = @([regex]::Matches($Matches['list'], '"([^"]+)"') | ForEach-Object { $_.Groups[1].Value })
        }
        [pscustomobject]@{ Id = $id; DependsOn = $dependsOn }
      }
    }

    # Same extraction as tests/MofEncryption.Tests.ps1.
    function script:Get-MofPassword {
      param([string] $Text)
      $rx = [regex]::new('Password\s*=\s*"(?<val>(?:[^"\\]|\\.)*)"', [System.Text.RegularExpressions.RegexOptions]::Singleline)
      foreach ($m in $rx.Matches($Text)) { $m.Groups['val'].Value }
    }
  }

  AfterAll {
    foreach ($cert in $script:Certificates) {
      Remove-Item -LiteralPath ('Cert:\CurrentUser\My\' + $cert.Thumbprint) -Force -ErrorAction SilentlyContinue
    }
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) {
      Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue
    }
  }

  Context 'shipped defaults (no Maintenance Solution)' {
    BeforeAll {
      $script:MofFolder = script:Invoke-SqlCompile -Name 'default' -Maintenance $false -ExampleSchedules $false
      $script:MofFile = Join-Path $script:MofFolder 'SQL1.mof'
      $script:Resources = @(script:Get-MofResource -Path $script:MofFile)
      $script:Ids = @($script:Resources | ForEach-Object { $_.Id })
    }

    It 'generates a MOF and a checksum for the SQL1 node' {
      Test-Path -LiteralPath $script:MofFile | Should -BeTrue
      Test-Path -LiteralPath ($script:MofFile + '.checksum') | Should -BeTrue
    }

    It 'contains <_>' -ForEach @(
      '[Service]SYSTEM_SvcSpoolerManualStopped'
      '[Service]SYSTEM_SvcAudioSrvManualStopped'
      '[Service]SYSTEM_SvcTWerSvcDisableStopped'
      '[Script]SYSTEM_EnableFileAndPrinterSharing'
      '[Script]SYSTEM_EnableRemoteEventLogManagement'
      '[File]APPLICATION_SqlGetSources'
      '[Group]MIDDLEWARE_AddSetupAccountToAdminGroup'
      '[SqlSetup]MIDDLEWARE_SqlMSSQLSERVER'
      '[SqlProtocol]MIDDLEWARE_SqlProtocolTcpEnabled'
      '[SqlProtocolTcpIP]MIDDLEWARE_SqlProtocolTcpIP'
      '[Service]MIDDLEWARE_SqlServerSvcAutomaticRunning'
      '[Service]MIDDLEWARE_SqlAgentSvcAutomaticRunning'
      '[Service]MIDDLEWARE_SqlBrowserSvcAutomaticRunning'
      '[SqlLogin]MIDDLEWARE_SqlLogin_CONTOSO-svcspssetup'
      '[SqlLogin]MIDDLEWARE_SqlLogin_CONTOSO-svcspsfarm'
      '[SqlRole]MIDDLEWARE_SqlSpsServerRole'
      '[SqlRole]MIDDLEWARE_SqlSpsServerRoleADMdbcreator'
      '[SqlRole]MIDDLEWARE_SqlSpsServerRoleADMsecurityadmin'
      '[SqlMemory]MIDDLEWARE_SqlMaxMemory'
      '[SqlMaxDop]MIDDLEWARE_SqlMaxDopTo1'
      '[PfxImport]MIDDLEWARE_SqlCertificateImport'
      '[SqlSecureConnection]MIDDLEWARE_SqlForceEncryption'
      '[Firewall]AddDatabaseEngineFirewallRule'
    ) {
      $script:Ids | Should -Contain $_
    }

    It 'chains the SQL resources with the expected DependsOn' {
      $dependsOn = @{}
      foreach ($resource in $script:Resources) { $dependsOn[$resource.Id] = $resource.DependsOn }
      $dependsOn['[SqlSetup]MIDDLEWARE_SqlMSSQLSERVER'] | Should -Contain '[File]APPLICATION_SqlGetSources'
      $dependsOn['[SqlProtocol]MIDDLEWARE_SqlProtocolTcpEnabled'] | Should -Contain '[SqlSetup]MIDDLEWARE_SqlMSSQLSERVER'
      $dependsOn['[SqlProtocolTcpIP]MIDDLEWARE_SqlProtocolTcpIP'] | Should -Contain '[SqlProtocol]MIDDLEWARE_SqlProtocolTcpEnabled'
      $dependsOn['[Firewall]AddDatabaseEngineFirewallRule'] | Should -Contain '[SqlProtocolTcpIP]MIDDLEWARE_SqlProtocolTcpIP'
      $dependsOn['[Service]MIDDLEWARE_SqlServerSvcAutomaticRunning'] | Should -Contain '[SqlSetup]MIDDLEWARE_SqlMSSQLSERVER'
      $dependsOn['[SqlRole]MIDDLEWARE_SqlSpsServerRoleADMdbcreator'] | Should -Contain '[SqlLogin]MIDDLEWARE_SqlLogin_CONTOSO-svcspsfarm'
      $dependsOn['[PfxImport]MIDDLEWARE_SqlCertificateImport'] | Should -Contain '[SqlSetup]MIDDLEWARE_SqlMSSQLSERVER'
      $dependsOn['[SqlSecureConnection]MIDDLEWARE_SqlForceEncryption'] | Should -Contain '[PfxImport]MIDDLEWARE_SqlCertificateImport'
      $dependsOn['[SqlSecureConnection]MIDDLEWARE_SqlForceEncryption'] | Should -Contain '[Group]MIDDLEWARE_AddSetupAccountToAdminGroup'
    }

    It 'has no DependsOn pointing to a resource missing from the MOF' {
      $dangling = @($script:Resources | ForEach-Object { $_.DependsOn } | Where-Object { $_ -notin $script:Ids } | Select-Object -Unique)
      $dangling.Count | Should -Be 0 -Because ('dangling DependsOn: ' + ($dangling -join ', '))
    }

    It 'does not contain any Maintenance Solution resource' {
      @($script:Ids | Where-Object { $_ -like '*Maintenance*' }).Count | Should -Be 0
    }

    It 'binds the SQL certificate thumbprint, not the error placeholder' {
      $text = Get-Content -LiteralPath $script:MofFile -Raw
      $text | Should -Match $script:SqlThumbprint
      $text | Should -Not -Match '"0{40}"'
    }

    It 'encrypts every credential and leaks no clear-text password' {
      $text = Get-Content -LiteralPath $script:MofFile -Raw
      $passwords = @(script:Get-MofPassword -Text $text)
      $passwords.Count | Should -BeGreaterThan 0
      @($passwords | Where-Object { -not $_.StartsWith('-----BEGIN CMS-----') }).Count | Should -Be 0
      $text | Should -Match 'ContentType\s*=\s*"PasswordEncrypted"'
      foreach ($dummy in $script:DummyPasswords) {
        $text.Contains($dummy) | Should -BeFalse -Because 'a dummy secret must never appear in clear text in the MOF'
      }
    }
  }

  Context 'Maintenance Solution without schedules' {
    BeforeAll {
      $mofFolder = script:Invoke-SqlCompile -Name 'maintenance' -Maintenance $true -ExampleSchedules $false
      $script:Resources = @(script:Get-MofResource -Path (Join-Path $mofFolder 'SQL1.mof'))
      $script:Ids = @($script:Resources | ForEach-Object { $_.Id })
    }

    It 'contains the Maintenance Solution SqlScript and its test script' {
      $script:Ids | Should -Contain '[SqlScript]MIDDLEWARE_SqlMaintenanceSolution'
      $script:Ids | Should -Contain '[File]MIDDLEWARE_SqlMaintenanceTestScript'
    }

    It 'runs the Maintenance Solution after the SQL setup, the sources copy and the test script' {
      $resource = $script:Resources | Where-Object { $_.Id -eq '[SqlScript]MIDDLEWARE_SqlMaintenanceSolution' }
      $resource.DependsOn | Should -Contain '[SqlSetup]MIDDLEWARE_SqlMSSQLSERVER'
      $resource.DependsOn | Should -Contain '[File]APPLICATION_SqlGetSources'
      $resource.DependsOn | Should -Contain '[File]MIDDLEWARE_SqlMaintenanceTestScript'
    }

    It 'does not contain MIDDLEWARE_SqlMaintenanceSchedules while Schedules is empty' {
      $script:Ids | Should -Not -Contain '[SqlScript]MIDDLEWARE_SqlMaintenanceSchedules'
      @($script:Ids | Where-Object { $_ -like '*MaintenanceSchedules*' }).Count | Should -Be 0
    }
  }

  Context 'Maintenance Solution with the example Schedules profile' {
    BeforeAll {
      $mofFolder = script:Invoke-SqlCompile -Name 'schedules' -Maintenance $true -ExampleSchedules $true
      $script:MofFile = Join-Path $mofFolder 'SQL1.mof'
      $script:Resources = @(script:Get-MofResource -Path $script:MofFile)
      $script:Ids = @($script:Resources | ForEach-Object { $_.Id })
    }

    It 'contains MIDDLEWARE_SqlMaintenanceSchedules and its three SQL files' {
      $script:Ids | Should -Contain '[SqlScript]MIDDLEWARE_SqlMaintenanceSchedules'
      $script:Ids | Should -Contain '[File]MIDDLEWARE_SqlMaintenanceSchedulesTestScript'
      $script:Ids | Should -Contain '[File]MIDDLEWARE_SqlMaintenanceSchedulesSetScript'
      $script:Ids | Should -Contain '[File]MIDDLEWARE_SqlMaintenanceSchedulesGetScript'
    }

    It 'creates the schedules after the Maintenance Solution and the generated files' {
      $resource = $script:Resources | Where-Object { $_.Id -eq '[SqlScript]MIDDLEWARE_SqlMaintenanceSchedules' }
      $resource.DependsOn | Should -Contain '[SqlScript]MIDDLEWARE_SqlMaintenanceSolution'
      $resource.DependsOn | Should -Contain '[File]MIDDLEWARE_SqlMaintenanceSchedulesTestScript'
      $resource.DependsOn | Should -Contain '[File]MIDDLEWARE_SqlMaintenanceSchedulesSetScript'
      $resource.DependsOn | Should -Contain '[File]MIDDLEWARE_SqlMaintenanceSchedulesGetScript'
    }

    It 'has no DependsOn pointing to a resource missing from the MOF' {
      $dangling = @($script:Resources | ForEach-Object { $_.DependsOn } | Where-Object { $_ -notin $script:Ids } | Select-Object -Unique)
      $dangling.Count | Should -Be 0 -Because ('dangling DependsOn: ' + ($dangling -join ', '))
    }

    It 'embeds a create-only schedule script for the example schedules' {
      $text = Get-Content -LiteralPath $script:MofFile -Raw
      $text | Should -Match 'sp_add_schedule'
      $text | Should -Match 'SPSKit - Weekdays 17:30'
    }

    It 'leaks no clear-text password' {
      $text = Get-Content -LiteralPath $script:MofFile -Raw
      @(script:Get-MofPassword -Text $text | Where-Object { -not $_.StartsWith('-----BEGIN CMS-----') }).Count | Should -Be 0
      foreach ($dummy in $script:DummyPasswords) {
        $text.Contains($dummy) | Should -BeFalse
      }
    }
  }

  Context 'Schedules declared while the Maintenance Solution is disabled' {
    BeforeAll {
      $mofFolder = script:Invoke-SqlCompile -Name 'schedules-disabled' -Maintenance $false -ExampleSchedules $true
      $script:Ids = @(script:Get-MofResource -Path (Join-Path $mofFolder 'SQL1.mof') | ForEach-Object { $_.Id })
    }

    It 'does not contain any Maintenance Solution or schedule resource' {
      @($script:Ids | Where-Object { $_ -like '*Maintenance*' }).Count | Should -Be 0
    }
  }
}
