<#
.SYNOPSIS
  Compiles scripts/pull/CfgAppPull.ps1 with dummy secrets and certificates and asserts on the MOF.

.NOTES
  Skipped outside an elevated Windows PowerShell 5.1 with the DSC modules installed.
  Details: wiki/Release-Process.md ("The compilation tests").
#>

BeforeDiscovery {
  . (Join-Path $PSScriptRoot 'CompileTestHelpers.ps1')
  $skipCompile = Get-CompileSkipReason -ScriptPath (Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/pull/CfgAppPull.ps1')
  if ($skipCompile) { Write-Warning "Skipping CfgAppPull compilation tests: $skipCompile" }
}

# Nothing runs outside this Describe, so a skipped run never creates certificates or files.
Describe 'CfgAppPull compilation' -Tag 'Compile' -Skip:($null -ne $skipCompile) {

  BeforeAll {
    . (Join-Path $PSScriptRoot 'CompileTestHelpers.ps1')
    $script:ConfigScript = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/pull/CfgAppPull.ps1'
    $script:ConfigData = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/pull/CfgAppPull.psd1'
    $script:Env = New-CompileTestEnvironment -ShareCertificate 'DscPull' -Account @(
      @{ Name = 'IISPULLAPP'; UserName = 'CONTOSO\svcpulliisapp' }
      @{ Name = 'DscPullCert'; UserName = 'DscPullCert' }
    )

    # The pull server reads its certificates locally, from <Data drive>\<last segment of SourcePath>.
    $script:ShareLeaf = 'CfgCompilePull' + [guid]::NewGuid().ToString('N').Substring(0, 8)
    $script:LocalShare = "$env:SystemDrive\$($script:ShareLeaf)"
    New-Item -ItemType Directory -Path $script:LocalShare -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $script:Env.Share 'DscPull.cer') -Destination $script:LocalShare

    # MOF text of a resource with the escaped backslashes decoded.
    function Get-DecodedBlock {
      param($Resource, [string] $Id)
      return (($Resource | Where-Object { $_.Id -eq $Id }).Text -replace '\\\\', '\')
    }

    function Invoke-PullCompile {
      param([string] $Name, [bool] $CustomReadAccess)
      $transform = {
        param([string] $Text, [bool] $CustomReadAccess, [string] $Leaf)
        $Text = Edit-Text $Text "(?m)^([ \t]*SourcePath[ \t]*=[ \t]*)'(?:''|[^'])*'" "{G1}'\\PULL\$Leaf'"
        if ($CustomReadAccess) {
          $Text = Edit-Text $Text "(?m)^([ \t]*ReadAccess[ \t]*=[ \t]*)@\('Authenticated Users'\)" "{G1}@('CONTOSO\svcspssetup', 'CONTOSO\Domain Computers')"
        }
        return $Text
      }
      $configFile = New-CompileConfigFile -Environment $script:Env -ConfigPath $script:ConfigData -Name $Name `
        -Transform $transform -TransformArgument @{ CustomReadAccess = $CustomReadAccess; Leaf = $script:ShareLeaf } -SystemDriveLetters
      return Invoke-CompileConfiguration -Environment $script:Env -ScriptPath $script:ConfigScript -ConfigFile $configFile -Name $Name
    }
  }

  AfterAll {
    if ($script:LocalShare) { Remove-Item -LiteralPath $script:LocalShare -Recurse -Force -ErrorAction SilentlyContinue }
    Remove-CompileTestEnvironment -Environment $script:Env
  }

  Context 'shipped defaults (share readable by Authenticated Users)' {
    BeforeAll {
      $script:MofFolder = Invoke-PullCompile -Name 'default' -CustomReadAccess $false
      $script:MofFile = Join-Path $script:MofFolder 'PULL.mof'
      $script:Resources = @(Get-MofResource -Path $script:MofFile)
      $script:Ids = @($script:Resources | ForEach-Object { $_.Id })
      $script:DependsOn = @{}
      foreach ($resource in $script:Resources) { $script:DependsOn[$resource.Id] = $resource.DependsOn }
    }

    It 'generates a MOF and a checksum for the PULL node' {
      Test-Path -LiteralPath $script:MofFile | Should -BeTrue
      Test-Path -LiteralPath ($script:MofFile + '.checksum') | Should -BeTrue
    }

    It 'contains <_>' -ForEach @(
      '[Service]SYSTEM_SvcSpoolerManualStopped'
      '[Service]SYSTEM_SvcAudioSrvManualStopped'
      '[Service]SYSTEM_SvcTWerSvcDisableStopped'
      '[Script]SYSTEM_FirewallBuiltInRulesCheck'
      '[Firewall]SYSTEM_FileAndPrinterSharing_FPS-SMB-In-TCP'
      '[Firewall]SYSTEM_RemoteEventLogManagement_RemoteEventLogSvc-In-TCP'
      '[PfxImport]APPLICATION_SharePointCert_DscPull'
      '[WindowsFeature]WindowsFeature-DSC-Service'
      '[WindowsFeature]WindowsFeature-Web-Server'
      '[WindowsFeature]WindowsFeature-Web-Asp-Net45'
      '[WebAppPool]MIDDLEWARE_DefaultAppPool'
      '[WebSite]MIDDLEWARE_RemoveDefaultWebSite'
      '[File]MIDDLEWARE_IIS-LogFolder'
      '[IisLogging]MIDDLEWARE_IIS-ConfigureLogFolder'
      '[File]MIDDLEWARE_IIS-LogFolderHTTPERR'
      '[Registry]MIDDLEWARE_IIS-RegLogFolderHTTPERR'
      '[xDscWebService]MIDDLEWARE_IIS-PSDSCPullServer'
      '[WebConfigProperty]MIDDLEWARE_PullServer_MaxRequestLength'
      '[WebConfigProperty]MIDDLEWARE_PullServer_MaxContentLength'
      '[Script]MIDDLEWARE_PullServer_WcfMaxMessageSize'
      '[File]MIDDLEWARE_PullServer_RegistrationKeyFile'
      '[Firewall]MIDDLEWARE_PSDSCPullServerRule'
      '[WebAppPool]MIDDLEWARE_PullServer_AppPool'
      '[File]PULLSERVER_SoftwarePackagesFolder'
      '[SmbShare]PULLSERVER_SoftwarePackagesShare'
    ) {
      $script:Ids | Should -Contain $_
    }

    It 'installs the features before the pull service and chains it to its settings' {
      $script:DependsOn['[xDscWebService]MIDDLEWARE_IIS-PSDSCPullServer'] | Should -Contain '[WindowsFeature]WindowsFeature-DSC-Service'
      $script:DependsOn['[xDscWebService]MIDDLEWARE_IIS-PSDSCPullServer'] | Should -Contain '[WindowsFeature]WindowsFeature-Web-Server'
      foreach ($id in '[WebConfigProperty]MIDDLEWARE_PullServer_MaxRequestLength', '[WebConfigProperty]MIDDLEWARE_PullServer_MaxContentLength',
        '[Script]MIDDLEWARE_PullServer_WcfMaxMessageSize', '[Firewall]MIDDLEWARE_PSDSCPullServerRule', '[WebAppPool]MIDDLEWARE_PullServer_AppPool') {
        $script:DependsOn[$id] | Should -Contain '[xDscWebService]MIDDLEWARE_IIS-PSDSCPullServer' -Because "$id is configured after the pull service"
      }
      $script:DependsOn['[IisLogging]MIDDLEWARE_IIS-ConfigureLogFolder'] | Should -Contain '[File]MIDDLEWARE_IIS-LogFolder'
      $script:DependsOn['[Registry]MIDDLEWARE_IIS-RegLogFolderHTTPERR'] | Should -Contain '[File]MIDDLEWARE_IIS-LogFolderHTTPERR'
      $script:DependsOn['[SmbShare]PULLSERVER_SoftwarePackagesShare'] | Should -Contain '[File]PULLSERVER_SoftwarePackagesFolder'
    }

    It 'has no DependsOn pointing to a resource missing from the MOF' {
      $dangling = @(Get-DanglingDependsOn -Resource $script:Resources)
      $dangling.Count | Should -Be 0 -Because ('dangling DependsOn: ' + ($dangling -join ', '))
    }

    It 'serves HTTPS with the pull certificate thumbprint, imported from the PFX' {
      $thumbprint = $script:Env.Thumbprint['DscPull']
      $thumbprint | Should -Match '^[0-9A-F]{40}$'
      foreach ($id in '[PfxImport]APPLICATION_SharePointCert_DscPull', '[xDscWebService]MIDDLEWARE_IIS-PSDSCPullServer') {
        $block = ($script:Resources | Where-Object { $_.Id -eq $id }).Text
        $block | Should -Match $thumbprint -Because "$id must use the thumbprint of the pull certificate"
        $block | Should -Not -Match '0{40}'
      }
    }

    It 'reads the PFX from the local SoftwarePackages folder, not from the UNC share' {
      $block = Get-DecodedBlock -Resource $script:Resources -Id '[PfxImport]APPLICATION_SharePointCert_DscPull'
      $block.Contains('Path = "' + $script:LocalShare + '\DscPull.pfx"') | Should -BeTrue
    }

    It 'publishes the local SoftwarePackages folder, readable by Authenticated Users only' {
      (Get-DecodedBlock -Resource $script:Resources -Id '[File]PULLSERVER_SoftwarePackagesFolder').Contains('DestinationPath = "' + $script:LocalShare + '"') | Should -BeTrue
      $block = Get-DecodedBlock -Resource $script:Resources -Id '[SmbShare]PULLSERVER_SoftwarePackagesShare'
      $block.Contains('Name = "' + $script:ShareLeaf + '"') | Should -BeTrue
      $block.Contains('Path = "' + $script:LocalShare + '"') | Should -BeTrue
      $block | Should -Match 'FullAccess\s*=\s*\{\s*"BUILTIN\\Administrators"\s*\}'
      $block | Should -Match 'ReadAccess\s*=\s*\{\s*"NT AUTHORITY\\Authenticated Users"\s*\}'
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

  Context 'SoftwarePackagesShare.ReadAccess overridden' {
    BeforeAll {
      $mofFolder = Invoke-PullCompile -Name 'readaccess' -CustomReadAccess $true
      $script:Resources = @(Get-MofResource -Path (Join-Path $mofFolder 'PULL.mof'))
    }

    It 'grants read access to the listed accounts only' {
      $block = Get-DecodedBlock -Resource $script:Resources -Id '[SmbShare]PULLSERVER_SoftwarePackagesShare'
      $block | Should -Match 'ReadAccess\s*=\s*\{\s*"CONTOSO\\svcspssetup"\s*,\s*"CONTOSO\\Domain Computers"\s*\}'
      $block | Should -Not -Match 'Authenticated Users'
    }

    It 'has no DependsOn pointing to a resource missing from the MOF' {
      $dangling = @(Get-DanglingDependsOn -Resource $script:Resources)
      $dangling.Count | Should -Be 0 -Because ('dangling DependsOn: ' + ($dangling -join ', '))
    }
  }
}
