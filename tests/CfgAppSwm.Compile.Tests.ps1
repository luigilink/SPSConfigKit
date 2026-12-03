<#
.SYNOPSIS
  Compiles scripts/swm/CfgAppSwm.ps1 with dummy secrets and certificates and asserts on the MOF.

.NOTES
  Skipped outside an elevated Windows PowerShell 5.1 with the DSC modules installed.
  Details: wiki/Release-Process.md ("The compilation tests").
#>

BeforeDiscovery {
  . (Join-Path $PSScriptRoot 'CompileTestHelpers.ps1')
  $skipCompile = Get-CompileSkipReason -ScriptPath (Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/swm/CfgAppSwm.ps1')
  if ($skipCompile) { Write-Warning "Skipping CfgAppSwm compilation tests: $skipCompile" }
}

# Nothing runs outside this Describe, so a skipped run never creates certificates or files.
Describe 'CfgAppSwm compilation' -Tag 'Compile' -Skip:($null -ne $skipCompile) {

  BeforeAll {
    . (Join-Path $PSScriptRoot 'CompileTestHelpers.ps1')
    $script:ConfigScript = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/swm/CfgAppSwm.ps1'
    $script:ConfigData = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/swm/CfgAppSwm.psd1'
    $script:Env = New-CompileTestEnvironment -ShareCertificate 'SharePointWorkflow' -Account @(
      @{ Name = 'ADSETUP'; UserName = 'CONTOSO\svcadsetup' }
      @{ Name = 'SETUP'; UserName = 'CONTOSO\svcspssetup' }
      @{ Name = 'SWM'; UserName = 'CONTOSO\svcswm' }
      @{ Name = 'SWMCertKey'; UserName = 'SWMCertKey' }
      @{ Name = 'SharePointWorkflowCert'; UserName = 'SharePointWorkflowCert' }
    )

    function Invoke-SwmCompile {
      param([string] $Name, [bool] $SslCertificate)
      $transform = {
        param([string] $Text, [bool] $SslCertificate)
        if (-not $SslCertificate) {
          $Text = Edit-Text $Text '(?m)^[ \t]*SslCertificateName[ \t]*=.*\n' ''
        }
        return $Text
      }
      $configFile = New-CompileConfigFile -Environment $script:Env -ConfigPath $script:ConfigData -Name $Name `
        -Transform $transform -TransformArgument @{ SslCertificate = $SslCertificate }
      return Invoke-CompileConfiguration -Environment $script:Env -ScriptPath $script:ConfigScript -ConfigFile $configFile -Name $Name
    }
  }

  AfterAll {
    Remove-CompileTestEnvironment -Environment $script:Env
  }

  Context 'shipped defaults (SSL certificate configured)' {
    BeforeAll {
      $script:MofFolder = Invoke-SwmCompile -Name 'ssl' -SslCertificate $true
      $script:MofFile = Join-Path $script:MofFolder 'SWM1.mof'
      $script:Resources = @(Get-MofResource -Path $script:MofFile)
      $script:Ids = @($script:Resources | ForEach-Object { $_.Id })
      $script:DependsOn = @{}
      foreach ($resource in $script:Resources) { $script:DependsOn[$resource.Id] = $resource.DependsOn }
    }

    It 'generates a MOF and a checksum for the SWM1 node' {
      Test-Path -LiteralPath $script:MofFile | Should -BeTrue
      Test-Path -LiteralPath ($script:MofFile + '.checksum') | Should -BeTrue
    }

    It 'contains <_>' -ForEach @(
      '[Service]SYSTEM_SvcSpoolerManualStopped'
      '[Service]SYSTEM_SvcAudioSrvManualStopped'
      '[Service]SYSTEM_SvcTWerSvcDisableStopped'
      '[Script]SYSTEM_EnableFileAndPrinterSharing'
      '[Script]SYSTEM_EnableRemoteEventLogManagement'
      '[Group]MIDDLEWARE_AddSWMAccountsToAdminGroup'
      '[WindowsFeature]WindowsFeature-Web-Server'
      '[WindowsFeature]WindowsFeature-Web-Asp-Net45'
      '[WebAppPool]MIDDLEWARE_DefaultAppPool'
      '[WebSite]MIDDLEWARE_RemoveDefaultWebSite'
      '[IisLogging]MIDDLEWARE_IIS-ConfigureLogFolder'
      '[Registry]MIDDLEWARE_IIS-RegLogFolderHTTPERR'
      '[File]MIDDLEWARE_SWMGetSources'
      '[Log]MIDDLEWARE_SWMGetSources_Completed'
      '[File]MIDDLEWARE_SWMLogFolder'
      '[Script]MIDDLEWARE_SWMInstallServiceFabric'
      '[MsiPackage]MIDDLEWARE_SWMInstallClient'
      '[MsiPackage]MIDDLEWARE_SWMInstallServer'
      '[SqlAlias]MIDDLEWARE_SWMSqlAlias'
      '[Script]MIDDLEWARE_SWMCreateServiceBusFarm'
      '[Script]MIDDLEWARE_SWMAddServiceBusHost'
      '[Log]MIDDLEWARE_SWMServiceBus_Completed'
      '[Script]MIDDLEWARE_SWMCreateServiceBusNamespace'
      '[Script]MIDDLEWARE_SWMCreateWorkflowFarm'
      '[Script]MIDDLEWARE_SWMAddWorkflowHost'
      '[PfxImport]MIDDLEWARE_SWMSslCertificateImport'
      '[Script]MIDDLEWARE_SWMSetSslCertificate'
      '[Script]MIDDLEWARE_SWMGrantSslKeyAccess'
      '[Log]MIDDLEWARE_SWM_Completed'
      '[Firewall]MIDDLEWARE_SWMHttpsFirewallRule'
    ) {
      $script:Ids | Should -Contain $_
    }

    It 'chains the installation and the two farms in order' {
      $script:DependsOn['[Script]MIDDLEWARE_SWMInstallServiceFabric'] | Should -Contain '[Log]MIDDLEWARE_SWMGetSources_Completed'
      $script:DependsOn['[MsiPackage]MIDDLEWARE_SWMInstallClient'] | Should -Contain '[Script]MIDDLEWARE_SWMInstallServiceFabric'
      $script:DependsOn['[MsiPackage]MIDDLEWARE_SWMInstallServer'] | Should -Contain '[MsiPackage]MIDDLEWARE_SWMInstallClient'
      $script:DependsOn['[Script]MIDDLEWARE_SWMCreateServiceBusFarm'] | Should -Contain '[MsiPackage]MIDDLEWARE_SWMInstallServer'
      $script:DependsOn['[Script]MIDDLEWARE_SWMCreateServiceBusFarm'] | Should -Contain '[SqlAlias]MIDDLEWARE_SWMSqlAlias'
      $script:DependsOn['[Script]MIDDLEWARE_SWMAddServiceBusHost'] | Should -Contain '[Script]MIDDLEWARE_SWMCreateServiceBusFarm'
      $script:DependsOn['[Script]MIDDLEWARE_SWMCreateServiceBusNamespace'] | Should -Contain '[Script]MIDDLEWARE_SWMAddServiceBusHost'
      $script:DependsOn['[Script]MIDDLEWARE_SWMCreateWorkflowFarm'] | Should -Contain '[Script]MIDDLEWARE_SWMAddServiceBusHost'
      $script:DependsOn['[Script]MIDDLEWARE_SWMAddWorkflowHost'] | Should -Contain '[Script]MIDDLEWARE_SWMCreateWorkflowFarm'
      $script:DependsOn['[Script]MIDDLEWARE_SWMAddWorkflowHost'] | Should -Contain '[Script]MIDDLEWARE_SWMCreateServiceBusNamespace'
    }

    It 'imports, binds and opens the SSL certificate before the completion marker' {
      $script:DependsOn['[PfxImport]MIDDLEWARE_SWMSslCertificateImport'] | Should -Contain '[Script]MIDDLEWARE_SWMAddWorkflowHost'
      $script:DependsOn['[Script]MIDDLEWARE_SWMSetSslCertificate'] | Should -Contain '[PfxImport]MIDDLEWARE_SWMSslCertificateImport'
      $script:DependsOn['[Script]MIDDLEWARE_SWMGrantSslKeyAccess'] | Should -Contain '[Script]MIDDLEWARE_SWMSetSslCertificate'
      $script:DependsOn['[Log]MIDDLEWARE_SWM_Completed'] | Should -Contain '[Script]MIDDLEWARE_SWMAddWorkflowHost'
      $script:DependsOn['[Log]MIDDLEWARE_SWM_Completed'] | Should -Contain '[Script]MIDDLEWARE_SWMGrantSslKeyAccess'
    }

    It 'has no DependsOn pointing to a resource missing from the MOF' {
      $dangling = @(Get-DanglingDependsOn -Resource $script:Resources)
      $dangling.Count | Should -Be 0 -Because ('dangling DependsOn: ' + ($dangling -join ', '))
    }

    It 'builds the node paths from the shipped drive letters: sources and installers on F:, logs on G:' {
      $block = { param($Id) ($script:Resources | Where-Object { $_.Id -eq $Id }).Text }
      Get-MofValue -Block (& $block '[File]MIDDLEWARE_SWMGetSources') -Name 'DestinationPath' | Should -Be 'F:\SoftwarePackages\SWM'
      Get-MofValue -Block (& $block '[File]MIDDLEWARE_SWMLogFolder') -Name 'DestinationPath' | Should -Be 'G:\LOGS\SWM'
      $client = & $block '[MsiPackage]MIDDLEWARE_SWMInstallClient'
      Get-MofValue -Block $client -Name 'Path' | Should -Be 'F:\SoftwarePackages\SWM\BIN\sharepointworkflowmanagerclient_x64.msi'
      Get-MofValue -Block $client -Name 'LogPath' | Should -Be 'G:\LOGS\SWM\SWMClientInstall.log'
    }

    It 'binds the SSL certificate thumbprint in the import and in the Workflow Manager binding' {
      $thumbprint = $script:Env.Thumbprint['SharePointWorkflow']
      $thumbprint | Should -Match '^[0-9A-F]{40}$'
      foreach ($id in '[PfxImport]MIDDLEWARE_SWMSslCertificateImport', '[Script]MIDDLEWARE_SWMSetSslCertificate') {
        $block = ($script:Resources | Where-Object { $_.Id -eq $id }).Text
        $block | Should -Match $thumbprint -Because "$id must use the thumbprint of the SSL certificate"
        $block | Should -Not -Match '0{40}'
      }
    }

    It 'passes the encrypted farm secrets to the Script resources that create and join the farms' {
      foreach ($id in '[Script]MIDDLEWARE_SWMCreateServiceBusFarm', '[Script]MIDDLEWARE_SWMAddServiceBusHost', '[Script]MIDDLEWARE_SWMCreateWorkflowFarm', '[Script]MIDDLEWARE_SWMAddWorkflowHost') {
        ($script:Resources | Where-Object { $_.Id -eq $id }).Text | Should -Match '-----BEGIN CMS-----' -Because "$id receives its secrets encrypted"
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

  Context 'without SslCertificateName' {
    BeforeAll {
      $mofFolder = Invoke-SwmCompile -Name 'nossl' -SslCertificate $false
      $script:Resources = @(Get-MofResource -Path (Join-Path $mofFolder 'SWM1.mof'))
      $script:Ids = @($script:Resources | ForEach-Object { $_.Id })
    }

    It 'does not contain any SSL certificate resource' {
      $script:Ids | Should -Not -Contain '[PfxImport]MIDDLEWARE_SWMSslCertificateImport'
      $script:Ids | Should -Not -Contain '[Script]MIDDLEWARE_SWMSetSslCertificate'
      $script:Ids | Should -Not -Contain '[Script]MIDDLEWARE_SWMGrantSslKeyAccess'
    }

    It 'still publishes the completion marker, right after the workflow host registration' {
      $marker = $script:Resources | Where-Object { $_.Id -eq '[Log]MIDDLEWARE_SWM_Completed' }
      $marker | Should -Not -BeNullOrEmpty
      $marker.DependsOn.Count | Should -Be 1
      $marker.DependsOn | Should -Contain '[Script]MIDDLEWARE_SWMAddWorkflowHost'
    }

    It 'has no DependsOn pointing to a resource missing from the MOF' {
      $dangling = @(Get-DanglingDependsOn -Resource $script:Resources)
      $dangling.Count | Should -Be 0 -Because ('dangling DependsOn: ' + ($dangling -join ', '))
    }
  }
}
