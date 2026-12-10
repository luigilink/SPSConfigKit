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

    # Compiles a variant that declares the previous client ProductIds (a commented example in the shipped psd1).
    function Invoke-SwmPreviousClientCompile {
      param([string] $Name, [string] $Value)
      $transform = {
        param([string] $Text, [string] $Value)
        return (Edit-Text $Text "(?m)^([ \t]*)#[ \t]*PreviousProductIds[ \t]*=[ \t]*@\([^\r\n]*\)" ('{G1}PreviousProductIds = ' + $Value))
      }
      $configFile = New-CompileConfigFile -Environment $script:Env -ConfigPath $script:ConfigData -Name $Name `
        -Transform $transform -TransformArgument @{ Value = $Value }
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
      '[Script]SYSTEM_FirewallBuiltInRulesCheck'
      '[Firewall]SYSTEM_FileAndPrinterSharing_FPS-SMB-In-TCP'
      '[Firewall]SYSTEM_RemoteEventLogManagement_RemoteEventLogSvc-In-TCP'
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
    }

    It 'copies the installers again when a file of the same name changed on the share (#158)' {
      $sources = ($script:Resources | Where-Object { $_.Id -eq '[File]MIDDLEWARE_SWMGetSources' }).Text
      Get-MofValue -Block $sources -Name 'Checksum' | Should -Be 'modifiedDate' -Because 'without a checksum DSC compares file names only and keeps an old MSI'
      Get-MofValue -Block $sources -Name 'Force' | Should -Be 'True'
    }

    It 'installs the client from the copied file' {
      $block = { param($Id) ($script:Resources | Where-Object { $_.Id -eq $Id }).Text }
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

  Context 'Workflow Manager client update (#116)' {
    BeforeAll {
      $mofFolder = Invoke-SwmPreviousClientCompile -Name 'previous' -Value "@('{11111111-1111-1111-1111-111111111111}', '{22222222-2222-2222-2222-222222222222}')"
      $script:Resources = @(Get-MofResource -Path (Join-Path $mofFolder 'SWM1.mof'))
    }

    It 'uninstalls every previous client from the client MSI, after Service Fabric and the log folder' {
      $expected = @{ 1 = '{11111111-1111-1111-1111-111111111111}'; 2 = '{22222222-2222-2222-2222-222222222222}' }
      $install = $script:Resources | Where-Object { $_.Id -eq '[MsiPackage]MIDDLEWARE_SWMInstallClient' }
      foreach ($index in 1, 2) {
        $remove = $script:Resources | Where-Object { $_.Id -eq "[MsiPackage]MIDDLEWARE_SWMRemoveClient$index" }
        $remove | Should -Not -BeNullOrEmpty
        Get-MofValue -Block $remove.Text -Name 'Ensure' | Should -Be 'Absent'
        Get-MofValue -Block $remove.Text -Name 'ProductId' | Should -Be $expected[$index]
        Get-MofValue -Block $remove.Text -Name 'Path' | Should -Be (Get-MofValue -Block $install.Text -Name 'Path')
        Get-MofValue -Block $remove.Text -Name 'LogPath' | Should -Be "G:\LOGS\SWM\SWMClientRemove$index.log"
        $remove.DependsOn | Should -Contain '[Script]MIDDLEWARE_SWMInstallServiceFabric'
        $remove.DependsOn | Should -Contain '[File]MIDDLEWARE_SWMLogFolder'
        $install.DependsOn | Should -Contain "[MsiPackage]MIDDLEWARE_SWMRemoveClient$index"
      }
      Get-MofValue -Block $install.Text -Name 'Ensure' | Should -Be 'Present'
    }

    It 'still installs the server after the client' {
      ($script:Resources | Where-Object { $_.Id -eq '[MsiPackage]MIDDLEWARE_SWMInstallServer' }).DependsOn | Should -Contain '[MsiPackage]MIDDLEWARE_SWMInstallClient'
    }

    It 'has no DependsOn pointing to a resource missing from the MOF' {
      $dangling = @(Get-DanglingDependsOn -Resource $script:Resources)
      $dangling.Count | Should -Be 0 -Because ('dangling DependsOn: ' + ($dangling -join ', '))
    }

    It 'adds no uninstall resource without a previous ProductId (shipped defaults)' {
      $mofFolder = Invoke-SwmCompile -Name 'previous-none' -SslCertificate $true
      $ids = @(Get-MofResource -Path (Join-Path $mofFolder 'SWM1.mof') | ForEach-Object { $_.Id })
      $ids | Should -Not -Contain '[MsiPackage]MIDDLEWARE_SWMRemoveClient1'
    }
  }

  Context 'invalid previous client ProductIds (#116)' {
    It 'refuses <Title> and leaves no MOF' -ForEach @(
      @{ Name = 'previous-invalid'; Title = 'a ProductId that is not a GUID'; Value = "@('not-a-guid')"; Message = "*PreviousProductIds must be MSI ProductIds*'not-a-guid'*" }
      @{ Name = 'previous-current'; Title = 'the ProductId of the client to install'; Value = "@('{CE257EBF-44F7-4CDD-8AB5-08DDE86FE024}')"; Message = '*PreviousProductIds must not contain WorkflowClient.ProductId*' }
    ) {
      { Invoke-SwmPreviousClientCompile -Name $Name -Value $Value 2>$null } | Should -Throw -ExpectedMessage $Message
      Test-Path -LiteralPath (Join-Path (Join-Path $script:Env.Work ('MOF-' + $Name)) 'SWM1.mof') | Should -BeFalse
    }
  }
}
