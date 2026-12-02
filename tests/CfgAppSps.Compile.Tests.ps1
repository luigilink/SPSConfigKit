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

  # Role split: every resource group below may only exist on its allowed nodes.
  $sharePointOnly = @(
    '[xCredSSP]SECURITY_CredSSPServer', '[xCredSSP]SECURITY_CredSSPClient', '[SqlAlias]MIDDLEWARE_SqlAlias_ADMIN',
    '[CertificateImport]MIDDLEWARE_TrustSqlServerCert', '[File]APPLICATION_SpsGetSources', '[SPInstallPrereqs]APPLICATION_SpsInstallPrereqs',
    '[SPInstall]APPLICATION_SpsInstallSharePoint', '[SPInstallLanguagePack]APPLICATION_SpsLangPack_frfr',
    '[SPProductUpdate]APPLICATION_SpsCumulativeUpdateUberInstallation', '[SPDistributedCacheService]APPLICATION_SpsEnableDistributedCache'
  )
  $oosOnly = @(
    '[File]APPLICATION_OOSGetSources', '[OfficeOnlineServerInstall]APPLICATION_OOSInstallBinaries',
    '[OfficeOnlineServerInstallLanguagePack]APPLICATION_OOSInstallLP', '[OfficeOnlineServerProductUpdate]APPLICATION_OOSInstallCU',
    '[PfxImport]APPLICATION_OOSCertificateImport', '[OfficeOnlineServerFarm]APPLICATION_CreateWACFarm'
  )
  # Disabled in the shipped file (Workflow Manager, Edge allowlist), not used by the shipped farm (secondary search
  # nodes, OOS join): no node may contain them.
  $absentEverywhere = @(
    '[File]APPLICATION_SpsWorkflowClientGetSources', '[MsiPackage]APPLICATION_SpsWorkflowClientInstall',
    '[Log]APPLICATION_SpsWorkflowClient_Completed', '[WaitForAll]PROCESS_SpsWaitForWorkflowManagerFarm',
    '[WaitForAll]PROCESS_SpsWaitForWorkflowClients', '[SPWorkflowService]APPLICATION_SpsWorkflowService',
    '[Log]APPLICATION_SpsWorkflow_Completed', '[Registry]SYSTEM_SPSAuthServerAllowList',
    '[WaitForAll]PROCESS_SpsWaitForSearchNodesJoin', '[OfficeOnlineServerMachine]APPLICATION_JoinWACFarm'
  )
  $roleGroups = @(
    @{ Group = 'master'; Allowed = @('APP1'); Ids = $master }
    @{ Group = 'joining node'; Allowed = @('WFE1', 'SCH1'); Ids = $joined }
    @{ Group = 'search'; Allowed = @('SCH1'); Ids = $search }
    @{ Group = 'Office Online Server'; Allowed = @('OOS1'); Ids = $oosOnly }
    @{ Group = 'SharePoint'; Allowed = @('APP1', 'WFE1', 'SCH1'); Ids = $sharePointOnly }
    @{ Group = 'disabled or unused'; Allowed = @(); Ids = $absentEverywhere }
  )
  $roleChecks = foreach ($group in $roleGroups) {
    foreach ($nodeName in 'APP1', 'WFE1', 'SCH1', 'OOS1') {
      if ($nodeName -notin $group.Allowed) { @{ NodeName = $nodeName; Group = $group.Group; Ids = $group.Ids } }
    }
  }

  # Properties of the farm resources, of the distributed cache and of the Central Administration binding.
  $farms = @(
    @{ NodeName = 'APP1'; Id = '[SPFarm]APPLICATION_SpsCreateSPFarm'; ServerRole = 'Application'; RunCentralAdmin = 'True' }
    @{ NodeName = 'WFE1'; Id = '[SPFarm]APPLICATION_SpsJoinSPFarm'; ServerRole = 'WebFrontEndWithDistributedCache'; RunCentralAdmin = 'False' }
    @{ NodeName = 'SCH1'; Id = '[SPFarm]APPLICATION_SpsJoinSPFarm'; ServerRole = 'Search'; RunCentralAdmin = 'False' }
  )
  $caches = @(
    @{ NodeName = 'APP1'; Ensure = 'Absent'; Size = '2048'; Order = @(); Farm = '[SPFarm]APPLICATION_SpsCreateSPFarm' }
    @{ NodeName = 'WFE1'; Ensure = 'Present'; Size = '2048'; Order = @('WFE1'); Farm = '[SPFarm]APPLICATION_SpsJoinSPFarm' }
    @{ NodeName = 'SCH1'; Ensure = 'Absent'; Size = '1024'; Order = @(); Farm = '[SPFarm]APPLICATION_SpsJoinSPFarm' }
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

    It '<NodeName> contains none of the <Group> resources' -ForEach $roleChecks {
      $present = @($Ids | Where-Object { $_ -in $script:Mof[$NodeName].Ids })
      $present.Count | Should -Be 0 -Because ("$NodeName must not contain: " + ($present -join ', '))
    }

    It 'generates exactly one MOF per node of the farm, and an LCM meta MOF carrying the encryption certificate' {
      $names = @(Get-ChildItem -LiteralPath $script:MofFolder -Filter '*.mof' | Where-Object { $_.Name -notlike '*.meta.mof' } |
          ForEach-Object { $_.BaseName } | Sort-Object)
      ($names -join ',') | Should -Be 'APP1,OOS1,SCH1,WFE1'
      foreach ($nodeName in $names) {
        $meta = Join-Path $script:MofFolder ($nodeName + '.meta.mof')
        Test-Path -LiteralPath $meta | Should -BeTrue -Because "$nodeName needs a meta MOF"
        (Get-Content -LiteralPath $meta -Raw) | Should -Match ('CertificateID\s*=\s*"' + $script:Env.DscThumbprint + '"')
      }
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

    It '<NodeName> sets the farm role, the Central Administration and the encryption level of <Id>' -ForEach $farms {
      $block = ($script:Mof[$NodeName].Resources | Where-Object { $_.Id -eq $Id }).Text
      Get-MofValue -Block $block -Name 'ServerRole' | Should -Be $ServerRole
      Get-MofValue -Block $block -Name 'RunCentralAdmin' | Should -Be $RunCentralAdmin
      Get-MofValue -Block $block -Name 'DatabaseConnectionEncryption' | Should -Be 'Optional'
      $block | Should -Not -Match 'DatabaseServerCertificateHostName' -Because 'the property must be omitted when no host name is configured'
    }

    It 'serves Central Administration over HTTPS on the master, bound to the Central Administration certificate' {
      $resources = $script:Mof['APP1'].Resources
      $farm = ($resources | Where-Object { $_.Id -eq '[SPFarm]APPLICATION_SpsCreateSPFarm' }).Text
      Get-MofValue -Block $farm -Name 'CentralAdministrationUrl' | Should -Be 'https://sharepoint-admin.contoso.com'
      Get-MofValue -Block $farm -Name 'CentralAdministrationPort' | Should -Be '443'
      $email = ($resources | Where-Object { $_.Id -eq '[SPOutgoingEmailSettings]APPLICATION_OutgoingEmailCA' }).Text
      Get-MofValue -Block $email -Name 'WebAppUrl' | Should -Be 'https://sharepoint-admin.contoso.com'
      $bind = Get-DecodedBlock -Resource $resources -Id '[Script]APPLICATION_SpsBindCentralAdminCertificate'
      $thumbprint = $script:Env.Thumbprint['SharePointAdmin']
      @([regex]::Matches($bind, [regex]::Escape($thumbprint))).Count | Should -BeGreaterOrEqual 2 -Because 'both the test and the set script must use the thumbprint'
      $bind | Should -Match 'sharepoint-admin\.contoso\.com'
    }

    It 'provisions the distributed cache on <NodeName> as the farm role requires' -ForEach $caches {
      $block = ($script:Mof[$NodeName].Resources | Where-Object { $_.Id -eq '[SPDistributedCacheService]APPLICATION_SpsEnableDistributedCache' })
      Get-MofValue -Block $block.Text -Name 'Ensure' | Should -Be $Ensure
      Get-MofValue -Block $block.Text -Name 'CacheSizeInMB' | Should -Be $Size
      @(Get-MofValue -Block $block.Text -Name 'ServerProvisionOrder') -join ',' | Should -Be ($Order -join ',') -Because 'only the cache nodes are provisioned in order (#75)'
      $block.DependsOn | Should -Contain $Farm
    }

    It 'makes the joining nodes wait for the cumulative update before they join the farm: <_>' -ForEach 'WFE1', 'SCH1' {
      ($script:Mof[$_].Resources | Where-Object { $_.Id -eq '[SPFarm]APPLICATION_SpsJoinSPFarm' }).DependsOn |
        Should -Contain '[SPProductUpdate]APPLICATION_SpsCumulativeUpdateUberInstallation'
    }

    It 'allows only the allowlisted managed accounts and the SharePoint certificates on the master' {
      $ids = $script:Mof['APP1'].Ids
      (@($ids | Where-Object { $_ -like '`[SPManagedAccount`]*' }) | Sort-Object) -join ',' |
        Should -Be '[SPManagedAccount]APPLICATION_SpsManagedAccount_FARM,[SPManagedAccount]APPLICATION_SpsManagedAccount_IISAPP,[SPManagedAccount]APPLICATION_SpsManagedAccount_SEARCH'
      (@($ids | Where-Object { $_ -like '`[SPCertificate`]*' }) | Sort-Object) -join ',' |
        Should -Be '[SPCertificate]APPLICATION_SpsPFXCert_SharePointAdminCert,[SPCertificate]APPLICATION_SpsPFXCert_SharePointCert'
    }

    It 'imports the AD sync connection from the configured forest and organizational unit' {
      $block = ($script:Mof['APP1'].Resources | Where-Object { $_.Id -eq '[SPUserProfileSyncConnection]APPLICATION_SpsSvcAppUserProfileSyncConnection' })
      Get-MofValue -Block $block.Text -Name 'Name' | Should -Be 'contoso-com'
      Get-MofValue -Block $block.Text -Name 'Forest' | Should -Be 'contoso.com'
      Get-MofValue -Block $block.Text -Name 'ConnectionType' | Should -Be 'ActiveDirectory'
      @(Get-MofValue -Block $block.Text -Name 'IncludedOUs') -join ',' | Should -Be 'OU=INT,DC=contoso,DC=com'
      $block.DependsOn | Should -Contain '[SPUserProfileServiceApp]APPLICATION_SpsSvcAppUserProfileServiceApp'
    }

    It 'waits for the other search nodes only when there are some (none in the shipped farm)' {
      $script:Mof['SCH1'].Ids | Should -Not -Contain '[WaitForAll]PROCESS_SpsWaitForSearchNodesJoin'
    }

    It 'installs, patches and imports the certificate of Office Online Server before creating its farm' {
      $dependsOn = @{}
      foreach ($resource in $script:Mof['OOS1'].Resources) { $dependsOn[$resource.Id] = $resource.DependsOn }
      $dependsOn['[OfficeOnlineServerInstall]APPLICATION_OOSInstallBinaries'] | Should -Contain '[File]APPLICATION_OOSGetSources'
      $dependsOn['[OfficeOnlineServerInstallLanguagePack]APPLICATION_OOSInstallLP'] | Should -Contain '[OfficeOnlineServerInstall]APPLICATION_OOSInstallBinaries'
      $dependsOn['[OfficeOnlineServerProductUpdate]APPLICATION_OOSInstallCU'] | Should -Contain '[OfficeOnlineServerInstallLanguagePack]APPLICATION_OOSInstallLP'
      $dependsOn['[PfxImport]APPLICATION_OOSCertificateImport'] | Should -Contain '[OfficeOnlineServerProductUpdate]APPLICATION_OOSInstallCU'
      $dependsOn['[OfficeOnlineServerFarm]APPLICATION_CreateWACFarm'] | Should -Contain '[PfxImport]APPLICATION_OOSCertificateImport'
      $cu = ($script:Mof['OOS1'].Resources | Where-Object { $_.Id -eq '[OfficeOnlineServerProductUpdate]APPLICATION_OOSInstallCU' }).Text
      @(Get-MofValue -Block $cu -Name 'Servers') -join ',' | Should -Be 'OOS1' -Because 'the cumulative update must target every Office Online Server node'
    }

    It 'trusts the SQL certificate in the machine root store on every SharePoint node: <_>' -ForEach 'APP1', 'WFE1', 'SCH1' {
      $block = ($script:Mof[$_].Resources | Where-Object { $_.Id -eq '[CertificateImport]MIDDLEWARE_TrustSqlServerCert' }).Text
      Get-MofValue -Block $block -Name 'Thumbprint' | Should -Be $script:Env.Thumbprint['SQLServer']
      Get-MofValue -Block $block -Name 'Path' | Should -Be ($script:Env.Share + '\SQLServer.cer')
      Get-MofValue -Block $block -Name 'Store' | Should -Be 'Root'
      Get-MofValue -Block $block -Name 'Location' | Should -Be 'LocalMachine'
    }

    It 'uses the thumbprint of its own certificate for the web application and Office Online Server' {
      $web = ($script:Mof['APP1'].Resources | Where-Object { $_.Id -eq '[SPWebApplication]APPLICATION_SpsWebApplication_SharePoint' }).Text
      Get-MofValue -Block $web -Name 'CertificateThumbprint' | Should -Be $script:Env.Thumbprint['SharePoint']
      $oos = ($script:Mof['OOS1'].Resources | Where-Object { $_.Id -eq '[PfxImport]APPLICATION_OOSCertificateImport' }).Text
      Get-MofValue -Block $oos -Name 'Thumbprint' | Should -Be $script:Env.Thumbprint['OfficeOnline']
    }

    It 'never carries the all-zero thumbprint of an unreadable certificate: <_>' -ForEach 'APP1', 'WFE1', 'SCH1', 'OOS1' {
      $script:Mof[$_].Text | Should -Not -Match '0{40}'
    }

    It 'derives the PFX paths from the share root' {
      foreach ($case in @(
          @{ Node = 'APP1'; Id = '[SPCertificate]APPLICATION_SpsPFXCert_SharePointCert'; Property = 'CertificateFilePath'; File = 'SharePoint.pfx' }
          @{ Node = 'APP1'; Id = '[SPCertificate]APPLICATION_SpsPFXCert_SharePointAdminCert'; Property = 'CertificateFilePath'; File = 'SharePointAdmin.pfx' }
          @{ Node = 'OOS1'; Id = '[PfxImport]APPLICATION_OOSCertificateImport'; Property = 'Path'; File = 'OfficeOnline.pfx' })) {
        $block = ($script:Mof[$case.Node].Resources | Where-Object { $_.Id -eq $case.Id }).Text
        Get-MofValue -Block $block -Name $case.Property | Should -Be ($script:Env.Share + '\' + $case.File)
      }
    }

    It 'runs the Central Administration binding with an encrypted setup credential' {
      $block = ($script:Mof['APP1'].Resources | Where-Object { $_.Id -eq '[Script]APPLICATION_SpsBindCentralAdminCertificate' }).Text
      $credential = Get-MofCredential -MofText $script:Mof['APP1'].Text -Block $block -Property 'PsDscRunAsCredential'
      $credential | Should -Not -BeNullOrEmpty
      $credential.UserName | Should -Be 'CONTOSO\svcspssetup'
      $credential.Encrypted | Should -BeTrue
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
