<#
.SYNOPSIS
  Pester tests for the scripts of scripts/init and their manifests (.psd1).

.DESCRIPTION
  The scripts of scripts/init need administrator rights and change disks, domain membership,
  certificates and downloads, so they are not run here. This suite checks what is safe on any
  platform:

    * every script parses, carries its help and keeps the parameters and the elevation
      requirement the documentation relies on;
    * the manifests load and are consistent with the script that reads them and with the Cfg*
      configurations (module versions, certificate share, data drive, files to download);
    * Invoke-SPSDownload (BITS first, Invoke-WebRequest as a fallback) with the transfers mocked.

  tests/InitScripts.Windows.Tests.ps1 runs the scripts that can be run on an elevated Windows
  PowerShell 5.1 session.

.NOTES
  Requires Pester 5.3 or later.
#>

#Requires -Version 5.1
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.3.0' }

BeforeDiscovery {
  $initScripts = @(
    @{ Name = 'Add-DscNodeToDomain'; Parameters = @('InputFile', 'SecretsFile'); Elevated = $true }
    @{ Name = 'Initialize-DscDisks'; Parameters = @('ConfigPath'); Elevated = $true }
    @{ Name = 'Initialize-DscEncryption'; Parameters = @('SourcePath', 'CertSubject', 'CertFileName', 'PfxPassword', 'NodeCertImportPath', 'NoPatch', 'Force'); Elevated = $null }
    @{ Name = 'Initialize-DscNode'; Parameters = @('InputFile', 'PfxPassword', 'PullMode', 'SkipModules', 'ShareAccessCredential'); Elevated = $true }
    @{ Name = 'Initialize-SoftwarePackages'; Parameters = @('InputFile'); Elevated = $true }
  )
  $manifests = @(
    @{ Name = 'Add-DscNodeToDomain'; Reverse = $true; Extra = @() }
    @{ Name = 'Initialize-DscNode'; Reverse = $true; Extra = @('Drives') }
    @{ Name = 'Initialize-SoftwarePackages'; Reverse = $true; Extra = @() }
  )
}

BeforeAll {
  . (Join-Path $PSScriptRoot 'CompileTestHelpers.ps1')
  $script:RepoRoot = Split-Path -Parent $PSScriptRoot
  $script:InitRoot = Join-Path $script:RepoRoot 'scripts/init'

  function Get-InitScriptAst {
    param([string] $Name)
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:InitRoot ($Name + '.ps1')), [ref]$null, [ref]$errors)
    [pscustomobject]@{ Ast = $ast; Errors = @($errors) }
  }

  # Top-level keys read as $configurationData.<Key> by a script.
  function Get-ManifestKeyRead {
    param([string] $Name)
    $text = Get-Content -LiteralPath (Join-Path $script:InitRoot ($Name + '.ps1')) -Raw
    @([regex]::Matches($text, '\$configurationData\.(\w+)') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
  }

  # The part of a path under the SoftwarePackages share, with a backslash separator.
  function ConvertTo-SharePath {
    param([string] $Path, [string] $SourcePath)
    $prefix = $SourcePath.TrimEnd('\') + '\'
    if ($Path.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)) { return $Path.Substring($prefix.Length) }
    return $Path
  }

  $script:DscNode = Import-PowerShellDataFile -LiteralPath (Join-Path $script:InitRoot 'Initialize-DscNode.psd1')
  $script:Packages = Import-PowerShellDataFile -LiteralPath (Join-Path $script:InitRoot 'Initialize-SoftwarePackages.psd1')
  $script:Configs = @{}
  foreach ($name in 'pdc/CfgAppPdc', 'pull/CfgAppPull', 'sql/CfgAppSql', 'swm/CfgAppSwm', 'sps/CfgAppSps') {
    $script:Configs[$name.Split('/')[1]] = Import-PowerShellDataFile -LiteralPath (Join-Path $script:RepoRoot "scripts/$name.psd1")
  }
}

Describe 'scripts/init: <Name>' -ForEach $initScripts {

  BeforeAll {
    $script:Parsed = Get-InitScriptAst -Name $Name
  }

  It 'parses without error' {
    $script:Parsed.Errors.Count | Should -Be 0 -Because (($script:Parsed.Errors | ForEach-Object { $_.Message }) -join '; ')
  }

  It 'documents itself with a synopsis and at least one example' {
    $help = $script:Parsed.Ast.GetHelpContent()
    $help | Should -Not -BeNullOrEmpty
    $help.Synopsis.Trim() | Should -Not -BeNullOrEmpty
    @($help.Examples).Count | Should -BeGreaterThan 0
  }

  It 'keeps the parameters the documentation relies on' {
    $declared = @($script:Parsed.Ast.ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath })
    foreach ($parameter in $Parameters) {
      $declared | Should -Contain $parameter
    }
  }

  It 'requires an elevated session' -Skip:($null -eq $Elevated) {
    $requirements = $script:Parsed.Ast.ScriptRequirements
    $requirements | Should -Not -BeNullOrEmpty
    $requirements.IsElevationRequired | Should -BeTrue
  }
}

Describe 'scripts/init manifest: <Name>.psd1' -ForEach $manifests {

  BeforeAll {
    $script:Manifest = Import-PowerShellDataFile -LiteralPath (Join-Path $script:InitRoot ($Name + '.psd1'))
    $script:KeysRead = Get-ManifestKeyRead -Name $Name
  }

  It 'loads and declares every key its script reads' {
    $script:KeysRead.Count | Should -BeGreaterThan 0
    foreach ($key in $script:KeysRead) {
      $script:Manifest.ContainsKey($key) | Should -BeTrue -Because "$Name.ps1 reads `$configurationData.$key"
    }
  }

  It 'is read in full by its script (no key the script ignores, except the documented ones)' -Skip:(-not $Reverse) {
    @($script:Manifest.Keys | Where-Object { $Extra -notcontains $_ } | Sort-Object) | Should -Be $script:KeysRead
  }
}

Describe 'Initialize-DscNode.psd1' {

  It 'pins every module to a unique name and a numeric version' {
    $names = @($script:DscNode.Modules | ForEach-Object { $_.Name })
    $names.Count | Should -BeGreaterThan 0
    @($names | Select-Object -Unique).Count | Should -Be $names.Count -Because 'a module listed twice is installed twice'
    foreach ($module in $script:DscNode.Modules) {
      $module.Version | Should -Match '^\d+\.\d+\.\d+(\.\d+)?$' -Because "$($module.Name) must be pinned to an exact version"
    }
  }

  It 'lists the DSC modules at the version of every Import-DscResource line of the scripts' {
    $pinned = @{}
    foreach ($module in $script:DscNode.Modules) { $pinned[$module.Name] = [version]$module.Version }
    $problems = @()
    foreach ($file in Get-ChildItem -LiteralPath (Join-Path $script:RepoRoot 'scripts') -Recurse -Filter '*.ps1') {
      foreach ($requirement in @(Get-DscModuleRequirement -ScriptPath $file.FullName)) {
        if (-not $pinned.ContainsKey($requirement.Name)) {
          $problems += "$($file.Name) imports $($requirement.Name) $($requirement.Version), missing from Initialize-DscNode.psd1"
        }
        elseif ($pinned[$requirement.Name] -ne $requirement.Version) {
          $problems += "$($file.Name) imports $($requirement.Name) $($requirement.Version), Initialize-DscNode.psd1 installs $($pinned[$requirement.Name])"
        }
      }
    }
    $problems | Should -BeNullOrEmpty -Because ($problems -join '; ')
  }

  It 'does not install a module that no script imports' {
    $imported = @()
    foreach ($file in Get-ChildItem -LiteralPath (Join-Path $script:RepoRoot 'scripts') -Recurse -Filter '*.ps1') {
      $imported += @(Get-DscModuleRequirement -ScriptPath $file.FullName | ForEach-Object { $_.Name })
    }
    $stale = @($script:DscNode.Modules | Where-Object { $imported -notcontains $_.Name } | ForEach-Object { $_.Name })
    $stale | Should -BeNullOrEmpty -Because ('no Import-DscResource line for: ' + ($stale -join ', '))
  }

  It 'describes the certificate that Initialize-DscEncryption.ps1 produces by default' {
    $parsed = Get-InitScriptAst -Name 'Initialize-DscEncryption'
    $default = @{}
    foreach ($parameter in $parsed.Ast.ParamBlock.Parameters) {
      if ($parameter.DefaultValue -is [System.Management.Automation.Language.StringConstantExpressionAst]) {
        $default[$parameter.Name.VariablePath.UserPath] = $parameter.DefaultValue.Value
      }
    }
    $certificate = $script:DscNode.Certificate
    $certificate.SourcePath | Should -Be $default['SourcePath']
    $certificate.CerFileName | Should -Be $default['CertFileName']
    $certificate.Subject | Should -Be ('CN=' + $default['CertSubject'])
    $certificate.PfxFileName | Should -Be ([System.IO.Path]::ChangeExtension($default['CertFileName'], 'pfx')) -Because 'the .pfx takes the base name of the .cer'
  }

  It 'agrees with the share and the data drive of every shipped configuration' {
    foreach ($name in $script:Configs.Keys) {
      $nonNodeData = $script:Configs[$name].NonNodeData
      $nonNodeData.SourcePath | Should -Be $script:DscNode.Certificate.SourcePath -Because "$name reads its certificates from the same share"
      $dataDisk = @($nonNodeData.Disks | Where-Object { $_.Type -eq 'Data' })
      $dataDisk.Count | Should -Be 1 -Because "$name declares one data disk"
      ($dataDisk[0].Letter.TrimEnd(':') + ':') | Should -Be $script:DscNode.Drives.Data -Because "$name and Initialize-DscNode.psd1 use the same data drive"
    }
  }
}

Describe 'Add-DscNodeToDomain.psd1' {

  It 'joins the domain that CfgAppPdc.psd1 creates, through the DNS server and the account of the shipped samples' {
    $join = Import-PowerShellDataFile -LiteralPath (Join-Path $script:InitRoot 'Add-DscNodeToDomain.psd1')
    $ads = $script:Configs['CfgAppPdc'].NonNodeData.ADS
    $join.DomainName | Should -Be $ads.DomainName
    @($join.DnsServers) | Should -Contain $ads.DnsServerAddress -Because 'the node resolves the domain through the domain controller'
    $secrets = Import-PowerShellDataFile -LiteralPath (Join-Path $script:RepoRoot 'scripts/Secrets.sample.psd1')
    @($secrets.serviceAccounts | ForEach-Object { $_.Name }) | Should -Contain $join.JoinAccount
  }
}

Describe 'Initialize-SoftwarePackages.psd1' {

  It 'describes every package completely, with a unique name' {
    $script:Packages.Repository | Should -Match '^[A-Za-z]:\\' -Because 'the repository is a local folder of the pull server'
    $names = @($script:Packages.SoftwarePackages | ForEach-Object { $_.Name })
    $names.Count | Should -BeGreaterThan 0
    @($names | Select-Object -Unique).Count | Should -Be $names.Count
    foreach ($package in $script:Packages.SoftwarePackages) {
      foreach ($key in 'Name', 'Description', 'FileName', 'Url', 'Path') {
        [string]$package[$key] | Should -Not -BeNullOrEmpty -Because "$($package.Name) needs a $key"
      }
      $package.Extract | Should -BeOfType [bool] -Because "$($package.Name) must say whether to extract it"
      $package.Url | Should -Match '^https://' -Because "$($package.Name) is downloaded over HTTPS"
      [System.IO.Path]::GetExtension($package.Url) | Should -Be ([System.IO.Path]::GetExtension($package.FileName)) -Because "$($package.Name): the file name keeps the type of the download"
      $package.Path | Should -Not -Match '^([A-Za-z]:|\\|/)' -Because "$($package.Name): the path is relative to the repository"
      $package.Path | Should -Not -Match '\.\.' -Because "$($package.Name): the path stays under the repository"
    }
  }

  It 'extracts disk images only, and a given file is downloaded once' {
    foreach ($package in $script:Packages.SoftwarePackages) {
      if ($package.Extract) {
        $package.FileName | Should -BeLike '*.iso' -Because "$($package.Name) is extracted by mounting a disk image"
      }
    }
    $targets = @($script:Packages.SoftwarePackages | ForEach-Object { (Join-Path $_.Path $_.FileName).ToLowerInvariant() })
    @($targets | Select-Object -Unique).Count | Should -Be $targets.Count
  }

  It 'publishes the folder of the share the configurations read from, on the data drive' {
    $leaf = ($script:DscNode.Certificate.SourcePath.TrimEnd('\') -split '\\')[-1]
    $script:Packages.Repository | Should -Be ($script:DscNode.Drives.Data + '\' + $leaf) -Because 'the share \\PULL\<leaf> is the folder <data drive>\<leaf> of the pull server'
  }

  It 'downloads the files that the shipped configurations expect, in the folders they expect' {
    $available = @($script:Packages.SoftwarePackages | ForEach-Object { ((Join-Path $_.Path $_.FileName) -replace '/', '\').ToLowerInvariant() })
    $sourcePath = $script:DscNode.Certificate.SourcePath
    $sps = $script:Configs['CfgAppSps'].NonNodeData
    $swm = $script:Configs['CfgAppSwm'].NonNodeData.SWM
    # The subfolders of the configurations, with the defaults of CfgAppSps.ps1 (BIN / LP / CU under <product>).
    $oosUpdates = if ($sps.OOS.Subfolders.CumulativeUpdate) { $sps.OOS.Subfolders.CumulativeUpdate } else { 'CU' }
    $spsLanguagePacks = if ($sps.SharePoint.Subfolders.LanguagePack) { $sps.SharePoint.Subfolders.LanguagePack } else { 'LP' }
    $expected = [ordered]@{
      'SharePoint cumulative update'         = ConvertTo-SharePath -Path $sps.SharePoint.UberCumulativeUpdate -SourcePath $sourcePath
      'Office Online Server update'          = 'OOS\' + $oosUpdates + '\' + $sps.OOS.CUFileName
      'Workflow Manager client (SharePoint)' = 'SWM\BIN\' + $sps.SharePoint.Workflow.ClientFileName
      'Service Fabric'                       = 'SWM\BIN\' + $swm.ServiceFabric.FileName
      'Workflow Manager client (SWM)'        = 'SWM\BIN\' + $swm.WorkflowClient.FileName
      'Workflow Manager server'              = 'SWM\BIN\' + $swm.WorkflowServer.FileName
      'SQL Maintenance Solution'             = 'SQL\' + $script:Configs['CfgAppSql'].NonNodeData.SQL.MaintenanceSolution.ScriptFileName
    }
    $problems = @()
    foreach ($item in $expected.GetEnumerator()) {
      if ($available -notcontains $item.Value.ToLowerInvariant()) {
        $problems += "$($item.Key): $($item.Value) is not downloaded"
      }
    }
    # A language pack is a disk image extracted into SPS\LP\<locale>.
    foreach ($language in $sps.SharePoint.LanguagePacks) {
      $folder = ('SPS\' + $spsLanguagePacks + '\' + $language).ToLowerInvariant()
      if (-not ($script:Packages.SoftwarePackages | Where-Object { $_.Extract -and $_.Path.ToLowerInvariant() -eq $folder })) {
        $problems += "SharePoint language pack ${language}: no extracted package in $folder"
      }
    }
    $problems | Should -BeNullOrEmpty -Because ($problems -join '; ')
  }
}

Describe 'Invoke-SPSDownload' {

  BeforeAll {
    $parsed = Get-InitScriptAst -Name 'Initialize-SoftwarePackages'
    $definition = $parsed.Ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Invoke-SPSDownload' }, $false) |
      Select-Object -First 1
    if (-not $definition) { throw 'Invoke-SPSDownload not found in Initialize-SoftwarePackages.ps1' }
    Invoke-Expression $definition.Extent.Text
    # Stand-ins, so the tests do not depend on the BitsTransfer module of the host.
    function Start-BitsTransfer { [CmdletBinding()] param($Source, $Destination) }
    $script:OutFile = Join-Path ([System.IO.Path]::GetTempPath()) ('SPSDownloadTest-' + [guid]::NewGuid().ToString('N').Substring(0, 8) + '.bin')
  }

  AfterAll {
    Remove-Item -LiteralPath $script:OutFile, ($script:OutFile + '.tmp') -Force -ErrorAction SilentlyContinue
  }

  BeforeEach {
    Mock Invoke-WebRequest { }
  }

  It 'downloads with BITS and does not use Invoke-WebRequest when BITS works' {
    Mock Start-BitsTransfer { }
    Invoke-SPSDownload -Uri 'https://example.test/file.iso' -OutFile $script:OutFile
    Should -Invoke Start-BitsTransfer -Times 1 -Exactly -ParameterFilter { $Source -eq 'https://example.test/file.iso' -and $Destination -eq $script:OutFile }
    Should -Invoke Invoke-WebRequest -Times 0 -Exactly
  }

  It 'warns, removes the partial BITS file and falls back to Invoke-WebRequest when BITS fails' {
    Mock Start-BitsTransfer { throw 'BITS is blocked' }
    Set-Content -LiteralPath ($script:OutFile + '.tmp') -Value 'partial'
    Invoke-SPSDownload -Uri 'https://example.test/file.iso' -OutFile $script:OutFile -WarningVariable warnings -WarningAction SilentlyContinue
    ($warnings -join ' ') | Should -BeLike '*BITS transfer failed (BITS is blocked)*Falling back to Invoke-WebRequest*'
    Test-Path -LiteralPath ($script:OutFile + '.tmp') | Should -BeFalse
    Should -Invoke Invoke-WebRequest -Times 1 -Exactly -ParameterFilter {
      $Uri -eq 'https://example.test/file.iso' -and $OutFile -eq $script:OutFile -and $PesterBoundParameters.UseBasicParsing -eq $true
    }
  }
}
