<#
.SYNOPSIS
  Compiles scripts/sps/CfgAppSps.ps1 with dummy secrets and certificates and asserts on the MOF of each node.

.NOTES
  Skipped outside an elevated Windows PowerShell 5.1 with the DSC modules installed.
  Details: wiki/Release-Process.md ("The compilation tests").
#>

BeforeDiscovery {
  . (Join-Path $PSScriptRoot 'CompileTestHelpers.ps1')
  $skipCompile = Get-CompileSkipReason -ScriptPath (Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/sps/CfgAppSps.ps1')
  if ($skipCompile) { Write-Warning "Skipping CfgAppSps compilation tests: $skipCompile" }

  # Resources every node of its role must contain (APP1 = master, WFE1 = web front end, SCH1 = search, OOS1 = Office Online Server).
  $allNodes = @(
    '[File]APPLICATION_SpsAddSoftwarePackages'
    '[Service]SYSTEM_SvcSpoolerManualStopped'
    '[Service]SYSTEM_SvcAudioSrvManualStopped'
    '[Service]SYSTEM_SvcTWerSvcDisableStopped'
    '[Script]SYSTEM_EnableFileAndPrinterSharing'
    '[Script]SYSTEM_EnableRemoteEventLogManagement'
    '[WindowsFeature]SYSTEM_ADS_Feature_RSAT-AD-Tools'
    '[Log]SYSTEM_AllNodes_Completed'
  )
  $sharePointNodes = @(
    '[Group]AddSPSetupAccountToAdminGroup'
    '[xCredSSP]SECURITY_CredSSPServer'
    '[xCredSSP]SECURITY_CredSSPClient'
    '[SqlAlias]MIDDLEWARE_SqlAlias_ADMIN'
    '[SqlAlias]MIDDLEWARE_SqlAlias_SEARCH'
    '[SqlAlias]MIDDLEWARE_SqlAlias_SERVICES'
    '[SqlAlias]MIDDLEWARE_SqlAlias_CONTENT'
    '[CertificateImport]MIDDLEWARE_TrustSqlServerCert'
    '[File]APPLICATION_SpsGetSources'
    '[SPInstallPrereqs]APPLICATION_SpsInstallPrereqs'
    '[WebSite]MIDDLEWARE_RemoveDefaultWebSite'
    '[File]MIDDLEWARE_IIS-LogFolder'
    '[IisLogging]MIDDLEWARE_IIS-ConfigureLogFolder'
    '[File]MIDDLEWARE_IIS-LogFolderHTTPERR'
    '[Registry]MIDDLEWARE_IIS-RegLogFolderHTTPERR'
    '[SPInstall]APPLICATION_SpsInstallSharePoint'
    '[Log]APPLICATION_SpsInstallSharePoint_Completed'
    '[SPInstallLanguagePack]APPLICATION_SpsLangPack_frfr'
    '[Log]APPLICATION_SpsInstallLanguagePack_frfr_Completed'
    '[File]APPLICATION_SpsApplyDiagLogFolder'
    '[File]APPLICATION_SpsApplyUsageLogFolder'
    '[SPProductUpdate]APPLICATION_SpsCumulativeUpdateUberInstallation'
    '[Log]APPLICATION_SpsCumulativeUpdateUberInstallation_Completed'
    '[SPDistributedCacheService]APPLICATION_SpsEnableDistributedCache'
  )
  $master = @(
    '[SPFarm]APPLICATION_SpsCreateSPFarm'
    '[Log]APPLICATION_SPSFarmCreated_Completed'
    '[SPManagedAccount]APPLICATION_SpsManagedAccount_FARM'
    '[SPManagedAccount]APPLICATION_SpsManagedAccount_IISAPP'
    '[SPManagedAccount]APPLICATION_SpsManagedAccount_SEARCH'
    '[SPCertificate]APPLICATION_SpsPFXCert_SharePointCert'
    '[SPCertificate]APPLICATION_SpsPFXCert_SharePointAdminCert'
    '[Script]APPLICATION_SpsBindCentralAdminCertificate'
    '[SPDiagnosticLoggingSettings]APPLICATION_SpsApplyDiagLogSettings'
    '[SPServiceAppPool]APPLICATION_SpsSvcAppMainServiceAppPool'
    '[SPStateServiceApp]APPLICATION_SpsSvcAppStateServiceApp'
    '[SPSessionStateService]APPLICATION_SpsSvcAppSessionStateServiceApp'
    '[SPUsageApplication]APPLICATION_SpsSvcAppUsageServiceApp'
    '[SPOutgoingEmailSettings]APPLICATION_OutgoingEmailCA'
    '[SPTimerJobState]APPLICATION_CEIPStaticJobDefinition'
    '[SPHealthAnalyzerRuleState]APPLICATION_SPHealthRuleDisableAppPoolAccountAdmin'
    '[SPManagedMetaDataServiceApp]APPLICATION_SpsSvcAppManagedMetadataServiceApp'
    '[SPWebApplication]APPLICATION_SpsWebApplication_SharePoint'
    '[SPDesignerSettings]APPLICATION_SpsWebAppDesignerSettings_SharePoint'
    '[SPCacheAccounts]APPLICATION_SpsWebAppCacheAccounts_SharePoint'
    '[SPWebAppPolicy]APPLICATION_SpsWebAppPolicy_SharePoint'
    '[SPManagedPath]APPLICATION_SPSWebAppManagedPath_Search'
    '[SPContentDatabase]APPLICATION_SpsWebApp_DSPS_CONTENT_MySite'
    '[SPSite]APPLICATION_SpsWebAppSite_MySiteHost'
    '[SPSite]APPLICATION_SpsWebAppSite_SearchCenter'
    '[SPAppManagementServiceApp]APPLICATION_SpsSvcAppAppManagementServiceApp'
    '[SPUserProfileServiceApp]APPLICATION_SpsSvcAppUserProfileServiceApp'
    '[SPUserProfileSyncConnection]APPLICATION_SpsSvcAppUserProfileSyncConnection'
    '[SPQuotaTemplate]APPLICATION_SpsMySiteQuotaTemplate'
    '[SPContentDatabase]APPLICATION_SpsMySiteContentDB_1'
    '[SPServiceAppSecurity]APPLICATION_ServiceAppSecurity_MMS_SharingPermissions'
    '[SPSubscriptionSettingsServiceApp]APPLICATION_SpsSvcAppSubscriptionSettingsServiceApp'
    '[SPAppCatalog]APPLICATION_SpsSvcMainAppCatalog'
    '[SPTrustedRootAuthority]APPLICATION_AddOOSTrustedRootAuthority'
    '[SPOfficeOnlineServerBinding]APPLICATION_CreateWOPIBinding'
    '[SPOfficeOnlineServerSupressionSettings]APPLICATION_OOSRemovePDFExtension'
    '[SPServiceIdentity]APPLICATION_SpsSvcAppSearchService'
    '[SPServiceIdentity]APPLICATION_SpsSvcAppSearchHostController'
    '[Log]APPLICATION_SPSMaster_Completed'
  )
  $joined = @(
    '[WaitForAll]PROCESS_SpsWaitForFarmCreated'
    '[SPFarm]APPLICATION_SpsJoinSPFarm'
    '[Log]APPLICATION_SPSNoMaster_Completed'
  )
  $search = @(
    '[SPSearchServiceApp]APPLICATION_SpsSvcAppSearchServiceApp'
    '[SPSearchTopology]APPLICATION_SpsSvcSearchTopo'
    '[SPSearchContentSource]APPLICATION_SpsSvcSearchContentSourceSPSites'
    '[SPSearchContentSource]APPLICATION_SpsSvcSearchContentSourceProfile'
    '[Log]APPLICATION_SPSearchServiceApp_Completed'
  )
  $oos = @(
    '[Group]AddSPSetupAccountToAdminGroup'
    '[WebSite]MIDDLEWARE_RemoveDefaultWebSite'
    '[File]MIDDLEWARE_IIS-LogFolder'
    '[IisLogging]MIDDLEWARE_IIS-ConfigureLogFolder'
    '[File]MIDDLEWARE_IIS-LogFolderHTTPERR'
    '[Registry]MIDDLEWARE_IIS-RegLogFolderHTTPERR'
    '[File]APPLICATION_OOSGetSources'
    '[Log]APPLICATION_OOSGetSources_Completed'
    '[OfficeOnlineServerInstall]APPLICATION_OOSInstallBinaries'
    '[OfficeOnlineServerInstallLanguagePack]APPLICATION_OOSInstallLP'
    '[OfficeOnlineServerProductUpdate]APPLICATION_OOSInstallCU'
    '[PfxImport]APPLICATION_OOSCertificateImport'
    '[OfficeOnlineServerFarm]APPLICATION_CreateWACFarm'
  )
  $expected = @{
    APP1 = $allNodes + $sharePointNodes + $master
    WFE1 = $allNodes + $sharePointNodes + $joined
    SCH1 = $allNodes + $sharePointNodes + $joined + $search
    OOS1 = $allNodes + $oos
  }
  $expectedResources = foreach ($nodeName in $expected.Keys) {
    foreach ($id in $expected[$nodeName]) { @{ NodeName = $nodeName; Id = $id } }
  }

  # Resources a node must NOT contain: the role split of the farm.
  $unexpectedResources = @(
    @{ NodeName = 'WFE1'; Id = '[SPFarm]APPLICATION_SpsCreateSPFarm' }
    @{ NodeName = 'SCH1'; Id = '[SPFarm]APPLICATION_SpsCreateSPFarm' }
    @{ NodeName = 'APP1'; Id = '[SPFarm]APPLICATION_SpsJoinSPFarm' }
    @{ NodeName = 'APP1'; Id = '[WaitForAll]PROCESS_SpsWaitForFarmCreated' }
    @{ NodeName = 'WFE1'; Id = '[SPServiceAppPool]APPLICATION_SpsSvcAppMainServiceAppPool' }
    @{ NodeName = 'SCH1'; Id = '[SPServiceAppPool]APPLICATION_SpsSvcAppMainServiceAppPool' }
    @{ NodeName = 'APP1'; Id = '[SPSearchServiceApp]APPLICATION_SpsSvcAppSearchServiceApp' }
    @{ NodeName = 'WFE1'; Id = '[SPSearchServiceApp]APPLICATION_SpsSvcAppSearchServiceApp' }
    @{ NodeName = 'APP1'; Id = '[SPSearchTopology]APPLICATION_SpsSvcSearchTopo' }
    @{ NodeName = 'WFE1'; Id = '[SPSearchTopology]APPLICATION_SpsSvcSearchTopo' }
    @{ NodeName = 'OOS1'; Id = '[SPInstall]APPLICATION_SpsInstallSharePoint' }
    @{ NodeName = 'OOS1'; Id = '[SPFarm]APPLICATION_SpsCreateSPFarm' }
    @{ NodeName = 'APP1'; Id = '[OfficeOnlineServerInstall]APPLICATION_OOSInstallBinaries' }
    @{ NodeName = 'SCH1'; Id = '[OfficeOnlineServerFarm]APPLICATION_CreateWACFarm' }
    @{ NodeName = 'APP1'; Id = '[MsiPackage]APPLICATION_SpsWorkflowClientInstall' }
    @{ NodeName = 'APP1'; Id = '[SPWorkflowService]APPLICATION_SpsWorkflowService' }
    @{ NodeName = 'APP1'; Id = '[Registry]SYSTEM_SPSAuthServerAllowList' }
  )
}

# Nothing runs outside this Describe, so a skipped run never creates certificates or files.
Describe 'CfgAppSps compilation' -Tag 'Compile' -Skip:($null -ne $skipCompile) {

  BeforeAll {
    . (Join-Path $PSScriptRoot 'CompileTestHelpers.ps1')
    $repoRoot = Split-Path -Parent $PSScriptRoot
    $script:ConfigScript = Join-Path $repoRoot 'scripts/sps/CfgAppSps.ps1'
    $script:ConfigData = Join-Path $repoRoot 'scripts/sps/CfgAppSps.psd1'
    $script:Env = New-CompileTestEnvironment -SecretsTemplate (Join-Path $repoRoot 'scripts/Secrets.sample.psd1') `
      -ShareCertificate 'DscPull', 'SharePoint', 'SharePointAdmin', 'OfficeOnline', 'SQLServer'

    # MOF text of a resource with the escaped backslashes decoded.
    function Get-DecodedBlock {
      param($Resource, [string] $Id)
      return (($Resource | Where-Object { $_.Id -eq $Id }).Text -replace '\\\\', '\')
    }
  }

  AfterAll {
    Remove-CompileTestEnvironment -Environment $script:Env
  }

  Context 'shipped defaults' {
    BeforeAll {
      $configFile = New-CompileConfigFile -Environment $script:Env -ConfigPath $script:ConfigData -Name 'default'
      $script:MofFolder = Invoke-CompileConfiguration -Environment $script:Env -ScriptPath $script:ConfigScript -ConfigFile $configFile -Name 'default'
      $script:Mof = @{}
      foreach ($nodeName in 'APP1', 'WFE1', 'SCH1', 'OOS1') {
        $file = Join-Path $script:MofFolder ($nodeName + '.mof')
        $resources = @()
        $text = ''
        if (Test-Path -LiteralPath $file) {
          $resources = @(Get-MofResource -Path $file)
          $text = Get-Content -LiteralPath $file -Raw
        }
        $script:Mof[$nodeName] = @{
          File      = $file
          Text      = $text
          Resources = $resources
          Ids       = @($resources | ForEach-Object { $_.Id })
        }
      }
    }

    It 'generates a MOF and a checksum for <_>' -ForEach 'APP1', 'WFE1', 'SCH1', 'OOS1' {
      Test-Path -LiteralPath $script:Mof[$_].File | Should -BeTrue
      Test-Path -LiteralPath ($script:Mof[$_].File + '.checksum') | Should -BeTrue
    }

    It '<NodeName> contains <Id>' -ForEach $expectedResources {
      $script:Mof[$NodeName].Ids | Should -Contain $Id
    }

    It '<NodeName> does not contain <Id>' -ForEach $unexpectedResources {
      $script:Mof[$NodeName].Ids | Should -Not -Contain $Id
    }

    It 'has no DependsOn pointing to a resource missing from the MOF of <_>' -ForEach 'APP1', 'WFE1', 'SCH1', 'OOS1' {
      $dangling = @(Get-DanglingDependsOn -Resource $script:Mof[$_].Resources)
      $dangling.Count | Should -Be 0 -Because ('dangling DependsOn: ' + ($dangling -join ', '))
    }

    It 'chains the installation of SharePoint on every SharePoint node: <_>' -ForEach 'APP1', 'WFE1', 'SCH1' {
      $dependsOn = @{}
      foreach ($resource in $script:Mof[$_].Resources) { $dependsOn[$resource.Id] = $resource.DependsOn }
      $dependsOn['[SPInstall]APPLICATION_SpsInstallSharePoint'] | Should -Contain '[SPInstallPrereqs]APPLICATION_SpsInstallPrereqs'
      $dependsOn['[SPInstallLanguagePack]APPLICATION_SpsLangPack_frfr'] | Should -Contain '[SPInstall]APPLICATION_SpsInstallSharePoint'
      $dependsOn['[SPProductUpdate]APPLICATION_SpsCumulativeUpdateUberInstallation'] | Should -Contain '[SPInstallLanguagePack]APPLICATION_SpsLangPack_frfr'
    }

    It 'creates the farm on the master after the SQL alias and the cumulative update, and configures it afterwards' {
      $dependsOn = @{}
      foreach ($resource in $script:Mof['APP1'].Resources) { $dependsOn[$resource.Id] = $resource.DependsOn }
      $dependsOn['[SPFarm]APPLICATION_SpsCreateSPFarm'] | Should -Contain '[SqlAlias]MIDDLEWARE_SqlAlias_ADMIN'
      $dependsOn['[SPFarm]APPLICATION_SpsCreateSPFarm'] | Should -Contain '[SPProductUpdate]APPLICATION_SpsCumulativeUpdateUberInstallation'
      $dependsOn['[Log]APPLICATION_SPSFarmCreated_Completed'] | Should -Contain '[SPFarm]APPLICATION_SpsCreateSPFarm'
      $dependsOn['[SPManagedAccount]APPLICATION_SpsManagedAccount_FARM'] | Should -Contain '[SPFarm]APPLICATION_SpsCreateSPFarm'
      $dependsOn['[SPCertificate]APPLICATION_SpsPFXCert_SharePointAdminCert'] | Should -Contain '[SPFarm]APPLICATION_SpsCreateSPFarm'
      $dependsOn['[Script]APPLICATION_SpsBindCentralAdminCertificate'] | Should -Contain '[SPCertificate]APPLICATION_SpsPFXCert_SharePointAdminCert'
      $dependsOn['[SPDiagnosticLoggingSettings]APPLICATION_SpsApplyDiagLogSettings'] | Should -Contain '[SPFarm]APPLICATION_SpsCreateSPFarm'
    }

    It 'makes the non-master nodes wait for the farm created by the master before they join it: <_>' -ForEach 'WFE1', 'SCH1' {
      $resources = $script:Mof[$_].Resources
      $wait = Get-DecodedBlock -Resource $resources -Id '[WaitForAll]PROCESS_SpsWaitForFarmCreated'
      $wait.Contains('ResourceName = "[Log]APPLICATION_SPSFarmCreated_Completed"') | Should -BeTrue
      $wait | Should -Match 'NodeName\s*=\s*\{\s*"APP1"\s*\}'
      $join = $resources | Where-Object { $_.Id -eq '[SPFarm]APPLICATION_SpsJoinSPFarm' }
      $join.DependsOn | Should -Contain '[WaitForAll]PROCESS_SpsWaitForFarmCreated'
      $join.DependsOn | Should -Contain '[SqlAlias]MIDDLEWARE_SqlAlias_ADMIN'
      ($resources | Where-Object { $_.Id -eq '[Log]APPLICATION_SPSNoMaster_Completed' }).DependsOn | Should -Contain '[SPFarm]APPLICATION_SpsJoinSPFarm'
    }

    It 'puts the search topology on the search node only, after the search service application' {
      $resources = $script:Mof['SCH1'].Resources
      $topology = $resources | Where-Object { $_.Id -eq '[SPSearchTopology]APPLICATION_SpsSvcSearchTopo' }
      $topology.DependsOn | Should -Contain '[SPSearchServiceApp]APPLICATION_SpsSvcAppSearchServiceApp'
      foreach ($component in 'Admin', 'Crawler', 'ContentProcessing', 'AnalyticsProcessing', 'QueryProcessing', 'IndexPartition') {
        $topology.Text | Should -Match ($component + '\s*=\s*\{\s*"SCH1"\s*\}') -Because "$component must be placed on SCH1 only"
      }
      (Get-DecodedBlock -Resource $resources -Id '[SPSearchTopology]APPLICATION_SpsSvcSearchTopo').Contains('FirstPartitionDirectory = "' + $env:SystemDrive + '\OfficeServer\Index"') | Should -BeTrue
      ($resources | Where-Object { $_.Id -eq '[SPSearchServiceApp]APPLICATION_SpsSvcAppSearchServiceApp' }).DependsOn | Should -Contain '[Log]APPLICATION_SPSNoMaster_Completed'
      foreach ($id in '[SPSearchContentSource]APPLICATION_SpsSvcSearchContentSourceSPSites', '[SPSearchContentSource]APPLICATION_SpsSvcSearchContentSourceProfile') {
        ($resources | Where-Object { $_.Id -eq $id }).DependsOn | Should -Contain '[SPSearchTopology]APPLICATION_SpsSvcSearchTopo'
      }
    }

    It 'waits for the other search nodes only when there are some (none in the shipped farm)' {
      $script:Mof['SCH1'].Ids | Should -Not -Contain '[WaitForAll]PROCESS_SpsWaitForSearchNodesJoin'
    }

    It 'installs the Office Online Server farm on its master and imports its certificate first' {
      $dependsOn = @{}
      foreach ($resource in $script:Mof['OOS1'].Resources) { $dependsOn[$resource.Id] = $resource.DependsOn }
      $dependsOn['[OfficeOnlineServerInstallLanguagePack]APPLICATION_OOSInstallLP'] | Should -Contain '[OfficeOnlineServerInstall]APPLICATION_OOSInstallBinaries'
      $dependsOn['[OfficeOnlineServerFarm]APPLICATION_CreateWACFarm'] | Should -Contain '[PfxImport]APPLICATION_OOSCertificateImport'
    }

    It 'uses the thumbprint of each certificate, not the all-zero error placeholder' {
      $sql = Get-DecodedBlock -Resource $script:Mof['APP1'].Resources -Id '[CertificateImport]MIDDLEWARE_TrustSqlServerCert'
      $sql.Contains($script:Env.Thumbprint['SQLServer']) | Should -BeTrue
      $admin = Get-DecodedBlock -Resource $script:Mof['APP1'].Resources -Id '[Script]APPLICATION_SpsBindCentralAdminCertificate'
      $admin.Contains($script:Env.Thumbprint['SharePointAdmin']) | Should -BeTrue
      $oos = Get-DecodedBlock -Resource $script:Mof['OOS1'].Resources -Id '[PfxImport]APPLICATION_OOSCertificateImport'
      $oos.Contains($script:Env.Thumbprint['OfficeOnline']) | Should -BeTrue
      foreach ($nodeName in 'APP1', 'WFE1', 'SCH1', 'OOS1') {
        $script:Mof[$nodeName].Text | Should -Not -Match '"0{40}"' -Because "$nodeName must not carry the thumbprint of an unreadable certificate"
      }
    }

    It 'derives the certificate paths from the share root' {
      $pfx = Get-DecodedBlock -Resource $script:Mof['APP1'].Resources -Id '[SPCertificate]APPLICATION_SpsPFXCert_SharePointCert'
      $pfx.Contains('CertificateFilePath = "' + $script:Env.Share + '\SharePoint.pfx"') | Should -BeTrue
    }

    It 'encrypts every credential and leaks no clear-text password: <_>' -ForEach 'APP1', 'WFE1', 'SCH1', 'OOS1' {
      $text = $script:Mof[$_].Text
      $passwords = @(Get-MofPassword -Text $text)
      $passwords.Count | Should -BeGreaterThan 0
      @($passwords | Where-Object { -not $_.StartsWith('-----BEGIN CMS-----') }).Count | Should -Be 0
      $text | Should -Match 'ContentType\s*=\s*"PasswordEncrypted"'
      foreach ($dummy in $script:Env.DummyPasswords) {
        $text.Contains($dummy) | Should -BeFalse -Because 'a dummy secret must never appear in clear text in the MOF'
      }
    }
  }
}
