<#
.SYNOPSIS
  Compiles scripts/sql/CfgAppSql.ps1 with dummy secrets and certificates and asserts on the MOF.

.NOTES
  Skipped outside an elevated Windows PowerShell 5.1 with the DSC modules installed.
  Details: wiki/Release-Process.md ("The compilation tests").
#>

BeforeDiscovery {
  . (Join-Path $PSScriptRoot 'CompileTestHelpers.ps1')
  $skipCompile = Get-CompileSkipReason -ScriptPath (Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/sql/CfgAppSql.ps1')
  if ($skipCompile) { Write-Warning "Skipping CfgAppSql compilation tests: $skipCompile" }
}

# Nothing runs outside this Describe, so a skipped run never creates certificates or files.
Describe 'CfgAppSql compilation' -Tag 'Compile' -Skip:($null -ne $skipCompile) {

  BeforeAll {
    . (Join-Path $PSScriptRoot 'CompileTestHelpers.ps1')
    $script:ConfigScript = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/sql/CfgAppSql.ps1'
    $script:ConfigData = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/sql/CfgAppSql.psd1'
    $script:Env = New-CompileTestEnvironment -ShareCertificate 'SQLServer' -Account @(
      @{ Name = 'ADSETUP'; UserName = 'CONTOSO\svcadsetup' }
      @{ Name = 'SETUP'; UserName = 'CONTOSO\svcspssetup' }
      @{ Name = 'SQLSERVER'; UserName = 'CONTOSO\svcsqlserver' }
      @{ Name = 'FARM'; UserName = 'CONTOSO\svcspsfarm' }
      @{ Name = 'SQLServerCert'; UserName = 'SQLServerCert' }
    )

    function Invoke-SqlCompile {
      param([string] $Name, [bool] $Maintenance, [bool] $ExampleSchedules)
      $transform = {
        param([string] $Text, [bool] $Maintenance, [bool] $ExampleSchedules)
        if ($Maintenance) {
          $Text = Edit-Text $Text '(?m)^([ \t]*InstallMaintenanceSolution[ \t]*=[ \t]*)\$false' '{G1}$true'
        }
        if ($ExampleSchedules) {
          # Uncomment the Schedules example and drop the empty default.
          $inExample = $false
          $found = $false
          $out = foreach ($line in ($Text -split "`r?`n")) {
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
          $Text = $out -join "`r`n"
        }
        return $Text
      }
      $configFile = New-CompileConfigFile -Environment $script:Env -ConfigPath $script:ConfigData -Name $Name `
        -Transform $transform -TransformArgument @{ Maintenance = $Maintenance; ExampleSchedules = $ExampleSchedules }
      return Invoke-CompileConfiguration -Environment $script:Env -ScriptPath $script:ConfigScript -ConfigFile $configFile -Name $Name
    }
  }

  AfterAll {
    Remove-CompileTestEnvironment -Environment $script:Env
  }

  Context 'shipped defaults (no Maintenance Solution)' {
    BeforeAll {
      $script:MofFolder = Invoke-SqlCompile -Name 'default' -Maintenance $false -ExampleSchedules $false
      $script:MofFile = Join-Path $script:MofFolder 'SQL1.mof'
      $script:Resources = @(Get-MofResource -Path $script:MofFile)
      $script:Ids = @($script:Resources | ForEach-Object { $_.Id })
    }

    It 'generates a MOF and a checksum for the SQL1 node' {
      Test-Path -LiteralPath $script:MofFile | Should -BeTrue
      Test-Path -LiteralPath ($script:MofFile + '.checksum') | Should -BeTrue
    }

    It 'enables the whole File and Printer Sharing (Domain) and Remote Event Log Management (Any) rule groups, one Firewall resource per rule (#145)' {
      $fileAndPrinter = @($script:Resources | Where-Object { $_.Id -like '`[Firewall`]SYSTEM_FileAndPrinterSharing_*' })
      $remoteEventLog = @($script:Resources | Where-Object { $_.Id -like '`[Firewall`]SYSTEM_RemoteEventLogManagement_*' })
      $fileAndPrinter.Count | Should -Be 16
      $remoteEventLog.Count | Should -Be 3
      # A missing built-in rule must stop the run: Firewall would otherwise create an unrestricted allow rule.
      foreach ($resource in $fileAndPrinter + $remoteEventLog) {
        $resource.DependsOn | Should -Contain '[Script]SYSTEM_FirewallBuiltInRulesCheck' -Because $resource.Id
      }
      foreach ($resource in $fileAndPrinter) {
        $resource.Text | Should -Match 'Profile\s*=\s*\{\s*"Domain"\s*\}' -Because $resource.Id
        $resource.Text | Should -Match 'Enabled\s*=\s*"True"' -Because $resource.Id
      }
      foreach ($resource in $remoteEventLog) {
        $resource.Text | Should -Match 'Profile\s*=\s*\{\s*"Any"\s*\}' -Because $resource.Id
        $resource.Text | Should -Match 'Enabled\s*=\s*"True"' -Because $resource.Id
      }
    }

    It 'contains <_>' -ForEach @(
      '[Service]SYSTEM_SvcSpoolerManualStopped'
      '[Service]SYSTEM_SvcAudioSrvManualStopped'
      '[Service]SYSTEM_SvcTWerSvcDisableStopped'
      '[Script]SYSTEM_FirewallBuiltInRulesCheck'
      '[Firewall]SYSTEM_FileAndPrinterSharing_FPS-SMB-In-TCP'
      '[Firewall]SYSTEM_RemoteEventLogManagement_RemoteEventLogSvc-In-TCP'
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
      $dangling = @(Get-DanglingDependsOn -Resource $script:Resources)
      $dangling.Count | Should -Be 0 -Because ('dangling DependsOn: ' + ($dangling -join ', '))
    }

    It 'does not contain any Maintenance Solution resource' {
      @($script:Ids | Where-Object { $_ -like '*Maintenance*' }).Count | Should -Be 0
    }

    It 'binds the SQL certificate thumbprint in the import and in the forced encryption' {
      $thumbprint = $script:Env.Thumbprint['SQLServer']
      $thumbprint | Should -Match '^[0-9A-F]{40}$'
      foreach ($id in '[PfxImport]MIDDLEWARE_SqlCertificateImport', '[SqlSecureConnection]MIDDLEWARE_SqlForceEncryption') {
        $block = ($script:Resources | Where-Object { $_.Id -eq $id }).Text
        $block | Should -Match $thumbprint -Because "$id must use the thumbprint of the SQL certificate"
        $block | Should -Not -Match '0{40}'
      }
    }

    It 'encrypts every credential and leaks no clear-text password' {
      $text = Get-Content -LiteralPath $script:MofFile -Raw
      $passwords = @(Get-MofPassword -Text $text)
      $passwords.Count | Should -BeGreaterThan 0
      @($passwords | Where-Object { -not $_.StartsWith('-----BEGIN CMS-----') }).Count | Should -Be 0
      $text | Should -Match 'ContentType\s*=\s*"PasswordEncrypted"'
      foreach ($dummy in $script:Env.DummyPasswords) {
        $text.Contains($dummy) | Should -BeFalse -Because 'a dummy secret must never appear in clear text in the MOF'
      }
    }
  }

  Context 'Maintenance Solution without schedules' {
    BeforeAll {
      $mofFolder = Invoke-SqlCompile -Name 'maintenance' -Maintenance $true -ExampleSchedules $false
      $script:Resources = @(Get-MofResource -Path (Join-Path $mofFolder 'SQL1.mof'))
      $script:Ids = @($script:Resources | ForEach-Object { $_.Id })
    }

    It 'contains the Maintenance Solution SqlScript and its test script' {
      $script:Ids | Should -Contain '[SqlScript]MIDDLEWARE_SqlMaintenanceSolution'
      $script:Ids | Should -Contain '[File]MIDDLEWARE_SqlMaintenanceTestScript'
    }

    It 'builds the generated SQL file path from the shipped Data drive letter' {
      $file = $script:Resources | Where-Object { $_.Id -eq '[File]MIDDLEWARE_SqlMaintenanceTestScript' }
      Get-MofValue -Block $file.Text -Name 'DestinationPath' | Should -Be 'F:\SoftwarePackages\SQL\Test-MaintenanceSolutionInstalled.sql'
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
      $mofFolder = Invoke-SqlCompile -Name 'schedules' -Maintenance $true -ExampleSchedules $true
      $script:MofFile = Join-Path $mofFolder 'SQL1.mof'
      $script:Resources = @(Get-MofResource -Path $script:MofFile)
      $script:Ids = @($script:Resources | ForEach-Object { $_.Id })
    }

    It 'contains MIDDLEWARE_SqlMaintenanceSchedules and its three SQL files' {
      $script:Ids | Should -Contain '[SqlScript]MIDDLEWARE_SqlMaintenanceSchedules'
      $script:Ids | Should -Contain '[File]MIDDLEWARE_SqlMaintenanceSchedulesTestScript'
      $script:Ids | Should -Contain '[File]MIDDLEWARE_SqlMaintenanceSchedulesSetScript'
      $script:Ids | Should -Contain '[File]MIDDLEWARE_SqlMaintenanceSchedulesGetScript'
    }

    It 'builds the three generated SQL file paths from the shipped Data drive letter' {
      foreach ($name in 'Test', 'Set', 'Get') {
        $file = $script:Resources | Where-Object { $_.Id -eq ('[File]MIDDLEWARE_SqlMaintenanceSchedules' + $name + 'Script') }
        Get-MofValue -Block $file.Text -Name 'DestinationPath' | Should -Be ('F:\SoftwarePackages\SQL\' + $name + '-MaintenanceSchedules.sql')
      }
    }

    It 'creates the schedules after the Maintenance Solution and the generated files' {
      $resource = $script:Resources | Where-Object { $_.Id -eq '[SqlScript]MIDDLEWARE_SqlMaintenanceSchedules' }
      $resource.DependsOn | Should -Contain '[SqlScript]MIDDLEWARE_SqlMaintenanceSolution'
      $resource.DependsOn | Should -Contain '[File]MIDDLEWARE_SqlMaintenanceSchedulesTestScript'
      $resource.DependsOn | Should -Contain '[File]MIDDLEWARE_SqlMaintenanceSchedulesSetScript'
      $resource.DependsOn | Should -Contain '[File]MIDDLEWARE_SqlMaintenanceSchedulesGetScript'
    }

    It 'has no DependsOn pointing to a resource missing from the MOF' {
      $dangling = @(Get-DanglingDependsOn -Resource $script:Resources)
      $dangling.Count | Should -Be 0 -Because ('dangling DependsOn: ' + ($dangling -join ', '))
    }

    It 'embeds a create-only schedule script for the example schedules' {
      $text = Get-Content -LiteralPath $script:MofFile -Raw
      $text | Should -Match 'sp_add_schedule'
      $text | Should -Match 'SPSKit - Weekdays 17:30'
    }

    It 'leaks no clear-text password' {
      $text = Get-Content -LiteralPath $script:MofFile -Raw
      @(Get-MofPassword -Text $text | Where-Object { -not $_.StartsWith('-----BEGIN CMS-----') }).Count | Should -Be 0
      foreach ($dummy in $script:Env.DummyPasswords) {
        $text.Contains($dummy) | Should -BeFalse
      }
    }
  }

  Context 'Schedules declared while the Maintenance Solution is disabled' {
    BeforeAll {
      $mofFolder = Invoke-SqlCompile -Name 'schedules-disabled' -Maintenance $false -ExampleSchedules $true
      $script:Ids = @(Get-MofResource -Path (Join-Path $mofFolder 'SQL1.mof') | ForEach-Object { $_.Id })
    }

    It 'does not contain any Maintenance Solution or schedule resource' {
      @($script:Ids | Where-Object { $_ -like '*Maintenance*' }).Count | Should -Be 0
    }
  }
}
