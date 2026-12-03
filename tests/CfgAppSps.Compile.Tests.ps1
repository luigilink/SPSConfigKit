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
    '[Script]SYSTEM_FirewallBuiltInRulesCheck'
    '[Firewall]SYSTEM_FileAndPrinterSharing_FPS-SMB-In-TCP'
    '[Firewall]SYSTEM_RemoteEventLogManagement_RemoteEventLogSvc-In-TCP'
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
  # Disabled in the shipped file (Workflow Manager, Edge allowlist, Kerberos and forms authentication of the web
  # application), not used by the shipped farm (secondary search nodes, OOS join): no node may contain them.
  $absentEverywhere = @(
    '[File]APPLICATION_SpsWorkflowClientGetSources', '[MsiPackage]APPLICATION_SpsWorkflowClientInstall',
    '[Log]APPLICATION_SpsWorkflowClient_Completed', '[WaitForAll]PROCESS_SpsWaitForWorkflowManagerFarm',
    '[WaitForAll]PROCESS_SpsWaitForWorkflowClients', '[SPWorkflowService]APPLICATION_SpsWorkflowService',
    '[Log]APPLICATION_SpsWorkflow_Completed', '[Registry]SYSTEM_SPSAuthServerAllowList',
    '[WaitForAll]PROCESS_SpsWaitForSearchNodesJoin', '[OfficeOnlineServerMachine]APPLICATION_JoinWACFarm',
    '[SPWebAppAuthentication]APPLICATION_SpsWebApplicationKerberos_SharePoint', '[SPWebAppAuthentication]APPLICATION_SpsWebApplicationFBA_SharePoint',
    '[WebConfigProperty]MIDDLEWARE_IIS-WindowsAuthUseAppPoolCredentials'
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
  # Invalid configurations: each must stop the compilation with a message naming the setting (the transforms
  # are defined at run time under the same Id).
  $invalidConfigurations = @(
    @{ Id = 'sql-level-invalid'; Title = 'an unknown SQL connection encryption level'; Message = "*DatabaseConnectionEncryption 'Sometimes' is invalid*Optional, Mandatory, Strict*" }
    @{ Id = 'sql-mandatory-no-host'; Title = 'the Mandatory encryption level without a certificate host name'; Message = "*'Mandatory' requires NonNodeData.SQL.DatabaseServerCertificateHostName*" }
    @{ Id = 'sql-strict-no-host'; Title = 'the Strict encryption level without a certificate host name'; Message = "*'Strict' requires NonNodeData.SQL.DatabaseServerCertificateHostName*" }
    @{ Id = 'oos-allservers'; Title = 'an Office Online Server node missing from OOS.AllServers'; Message = '*NonNodeData.OOS.AllServers is missing IsOOSServer node(s): OOS1*' }
    @{ Id = 'workflow-missing-setting'; Title = 'Workflow enabled with a missing setting'; Message = '*Workflow is enabled but these settings are missing: ClientProductId*' }
    @{ Id = 'workflow-http'; Title = 'an http Workflow host URI without AllowOAuthHttp'; Message = '*Workflow.HostUri uses http*AllowOAuthHttp*' }
    @{ Id = 'workflow-previous-invalid'; Title = 'a Workflow previous client ProductId that is not a GUID'; Message = "*ClientPreviousProductIds must be MSI ProductIds*'not-a-guid'*" }
    @{ Id = 'workflow-previous-current'; Title = 'a Workflow previous client ProductId equal to the new one'; Message = '*ClientPreviousProductIds must not contain ClientProductId*' }
    @{ Id = 'ca-cert-missing'; Title = 'HTTPS Central Administration without the SharePointAdminCert certificate'; Message = "*no ADC certificate named 'SharePointAdminCert'*" }
    @{ Id = 'sql-trust-cert-missing'; Title = 'a SQL trust certificate that is not an ADC certificate'; Message = "*no ADC certificate named 'MissingCert'*" }
    @{ Id = 'sync-account'; Title = 'a user profile sync account that is not in the DOMAIN\user form'; Message = "*SyncAccount 'DscPullCert' resolves to UserName 'DscPullCert'*" }
    @{ Id = 'mysite-webapp'; Title = 'a My Site web application URL that matches no web application'; Message = '*MySite.WebAppUrl (https://other.contoso.com) does not match any declared WebApplications Url*' }
    @{ Id = 'mysite-host-mismatch'; Title = 'a My Site host location outside the My Site web application'; Message = '*MySite.WebAppUrl (https://sharepoint.contoso.com) is not the web application that hosts the My Site host location (https://other.contoso.com)*' }
    @{ Id = 'mysite-quota-max'; Title = 'a My Site quota larger than the content database'; Message = '*QuotaMaxMB (2048 MB) exceeds MaxDBSizeGB (1 GB)*' }
    @{ Id = 'mysite-quota-warning'; Title = 'a My Site quota warning above the quota'; Message = '*QuotaWarningMB (4096 MB) exceeds QuotaMaxMB (2048 MB)*' }
    @{ Id = 'mysite-site-max'; Title = 'a My Site maximum site count of zero'; Message = '*MySite.MaximumSiteCount must be a positive value*' }
    @{ Id = 'mysite-site-warning'; Title = 'a My Site warning site count above the maximum'; Message = '*WarningSiteCount (20) exceeds MaximumSiteCount (10)*' }
    @{ Id = 'mysite-databases'; Title = 'a My Site number of databases of zero'; Message = '*NumberOfDatabases (0) must be a positive value*' }
    @{ Id = 'no-encryption-certificate'; Title = 'credentials without the document encryption certificate'; Message = '*encrypted passwords as plain text*' }
    @{ Id = 'webapp-auth-invalid'; Title = 'an unknown web application authentication'; Message = "*WebApplications 'SharePoint': Authentication 'Negotiate' is invalid*NTLM, Kerberos*" }
  )
}

# Nothing runs outside this Describe, so a skipped run never creates certificates or files.
Describe 'CfgAppSps compilation' -Tag 'Compile' -Skip:($null -ne $skipCompile) {

  BeforeAll {
    . (Join-Path $PSScriptRoot 'CompileTestHelpers.ps1')
    $repoRoot = Split-Path -Parent $PSScriptRoot
    $script:ConfigScript = Join-Path $repoRoot 'scripts/sps/CfgAppSps.ps1'
    $script:ConfigData = Join-Path $repoRoot 'scripts/sps/CfgAppSps.psd1'
    # Resources that identify a role (the discovery lists are not visible at run time).
    $script:MasterIds = '[SPFarm]APPLICATION_SpsCreateSPFarm', '[SPServiceAppPool]APPLICATION_SpsSvcAppMainServiceAppPool',
    '[SPWebApplication]APPLICATION_SpsWebApplication_SharePoint', '[Log]APPLICATION_SPSMaster_Completed'
    $script:SearchIds = '[SPSearchServiceApp]APPLICATION_SpsSvcAppSearchServiceApp', '[SPSearchTopology]APPLICATION_SpsSvcSearchTopo',
    '[SPSearchContentSource]APPLICATION_SpsSvcSearchContentSourceSPSites', '[SPSearchContentSource]APPLICATION_SpsSvcSearchContentSourceProfile',
    '[Log]APPLICATION_SPSearchServiceApp_Completed'
    $script:JoinedIds = '[WaitForAll]PROCESS_SpsWaitForFarmCreated', '[SPFarm]APPLICATION_SpsJoinSPFarm', '[Log]APPLICATION_SPSNoMaster_Completed'
    $script:Env = New-CompileTestEnvironment -SecretsTemplate (Join-Path $repoRoot 'scripts/Secrets.sample.psd1') `
      -ShareCertificate 'DscPull', 'SharePoint', 'SharePointAdmin', 'OfficeOnline', 'SQLServer'

    # MOF text of a resource with the escaped backslashes decoded.
    function Get-DecodedBlock {
      param($Resource, [string] $Id)
      return (($Resource | Where-Object { $_.Id -eq $Id }).Text -replace '\\\\', '\')
    }

    # Compiles a variant of the shipped psd1 (the transform receives and returns its text).
    function Invoke-SpsCompile {
      param([string] $Name, [scriptblock] $Transform)
      $configFile = New-CompileConfigFile -Environment $script:Env -ConfigPath $script:ConfigData -Name $Name -Transform $Transform
      return Invoke-CompileConfiguration -Environment $script:Env -ScriptPath $script:ConfigScript -ConfigFile $configFile -Name $Name
    }

    # Reads every node MOF of a folder: file, text, resources and resource ids by node name.
    function Read-SpsMof {
      param([string] $Folder)
      $mof = @{}
      foreach ($file in @(Get-ChildItem -LiteralPath $Folder -Filter '*.mof' | Where-Object { $_.Name -notlike '*.meta.mof' })) {
        $resources = @(Get-MofResource -Path $file.FullName)
        $mof[$file.BaseName] = @{
          File      = $file.FullName
          Text      = (Get-Content -LiteralPath $file.FullName -Raw)
          Resources = $resources
          Ids       = @($resources | ForEach-Object { $_.Id })
        }
      }
      return $mof
    }

    function Get-SpsResource {
      param($Mof, [string] $NodeName, [string] $Id)
      return ($Mof[$NodeName].Resources | Where-Object { $_.Id -eq $Id })
    }

    # The authentication modes of an SPWebAppAuthentication block as 'AuthenticationMethod/WindowsAuthMethod',
    # read from its embedded MSFT_SPWebAppAuthenticationMode instances.
    function Get-SpsAuthenticationMode {
      param([string] $MofText, [string] $Block)
      foreach ($reference in @([regex]::Matches($Block, '\$(MSFT_SPWebAppAuthenticationMode\w+)'))) {
        $body = [regex]::Match($MofText, '(?s)instance of MSFT_SPWebAppAuthenticationMode as \$' + [regex]::Escape($reference.Groups[1].Value) + '\s*\{(?<body>.*?)\};').Groups['body'].Value
        $method = [regex]::Match($body, 'AuthenticationMethod\s*=\s*"(?<v>[^"]*)"').Groups['v'].Value
        $windowsMethod = [regex]::Match($body, 'WindowsAuthMethod\s*=\s*"(?<v>[^"]*)"').Groups['v'].Value
        '{0}/{1}' -f $method, $windowsMethod
      }
    }

    # Enables the Workflow block of the shipped psd1.
    function Enable-SpsWorkflow {
      param([string] $Text)
      return (Edit-Text $Text '(?ms)(Workflow[ \t]*=[ \t]*@\{[ \t]*\n(?:[ \t]*#[^\n]*\n)*[ \t]*Enabled[ \t]*=[ \t]*)\$false' '{G1}$true')
    }

    # Enables the Workflow block and declares the previous client ProductIds (a commented example in the shipped psd1).
    function Set-SpsWorkflowPreviousClient {
      param([string] $Text, [string] $Value)
      $Text = Enable-SpsWorkflow -Text $Text
      return (Edit-Text $Text "(?m)^([ \t]*)#[ \t]*ClientPreviousProductIds[ \t]*=[ \t]*@\([^\r\n]*\)" ('{G1}ClientPreviousProductIds = ' + $Value))
    }

    # Compiles an invalid variant: whether it threw, the message, and the node MOFs left behind.
    function Invoke-SpsFailure {
      param([string] $Name, [scriptblock] $Transform)
      $configFile = New-CompileConfigFile -Environment $script:Env -ConfigPath $script:ConfigData -Name $Name -Transform $Transform
      $result = @{ Threw = $false }
      # DSC may report the real message as a non-terminating error before its generic terminating one.
      $messages = New-Object System.Collections.Generic.List[string]
      try {
        Invoke-CompileConfiguration -Environment $script:Env -ScriptPath $script:ConfigScript -ConfigFile $configFile -Name $Name 2>&1 |
          ForEach-Object { if ($_ -is [System.Management.Automation.ErrorRecord]) { $messages.Add($_.Exception.Message) } }
      }
      catch { $result.Threw = $true; $messages.Add($_.Exception.Message) }
      $result.Message = $messages -join "`n"
      $result.MofCount = @(Get-ChildItem -Path (Join-Path $script:Env.Work ('MOF-' + $Name)) -Filter '*.mof' -ErrorAction SilentlyContinue).Count
      return [pscustomobject]$result
    }

    # The invalid variants, by Id (see $invalidConfigurations in BeforeDiscovery).
    $script:InvalidTransforms = @{
      'sql-level-invalid'        = { param([string] $Text) Edit-Text $Text "(?m)^([ \t]*DatabaseConnectionEncryption[ \t]*=[ \t]*)'Optional'" "{G1}'Sometimes'" }
      'sql-mandatory-no-host'    = { param([string] $Text) Edit-Text $Text "(?m)^([ \t]*DatabaseConnectionEncryption[ \t]*=[ \t]*)'Optional'" "{G1}'Mandatory'" }
      'sql-strict-no-host'       = { param([string] $Text) Edit-Text $Text "(?m)^([ \t]*DatabaseConnectionEncryption[ \t]*=[ \t]*)'Optional'" "{G1}'Strict'" }
      'oos-allservers'           = { param([string] $Text) Edit-Text $Text "(?m)^([ \t]*AllServers[ \t]*=[ \t]*)@\('OOS1'\)" "{G1}@('OOS9')" }
      'workflow-missing-setting' = {
        param([string] $Text)
        Edit-Text (Enable-SpsWorkflow -Text $Text) "(?m)^([ \t]*ClientProductId[ \t]*=[ \t]*)'[^']*'" "{G1}''"
      }
      'workflow-http'            = {
        param([string] $Text)
        Edit-Text (Enable-SpsWorkflow -Text $Text) "(?m)^([ \t]*HostUri[ \t]*=[ \t]*')https:" '{G1}http:'
      }
      'workflow-previous-invalid' = { param([string] $Text) Set-SpsWorkflowPreviousClient -Text $Text -Value "@('not-a-guid')" }
      'workflow-previous-current' = { param([string] $Text) Set-SpsWorkflowPreviousClient -Text $Text -Value "@('{CE257EBF-44F7-4CDD-8AB5-08DDE86FE024}')" }
      'ca-cert-missing'          = { param([string] $Text) Edit-Text $Text "(?m)^([ \t]*Name[ \t]*=[ \t]*)'SharePointAdminCert'" "{G1}'RenamedAdminCert'" }
      'sql-trust-cert-missing'   = { param([string] $Text) Edit-Text $Text "(?m)^([ \t]*CertificateName[ \t]*=[ \t]*)'SQLServerCert'" "{G1}'MissingCert'" }
      'sync-account'             = { param([string] $Text) Edit-Text $Text "(?m)^([ \t]*SyncAccount[ \t]*=[ \t]*)'ADSYNC'" "{G1}'DscPullCert'" }
      'mysite-webapp'            = { param([string] $Text) Edit-Text $Text "(?m)^([ \t]*WebAppUrl[ \t]*=[ \t]*)'https://sharepoint.contoso.com'" "{G1}'https://other.contoso.com'" }
      'mysite-host-mismatch'     = { param([string] $Text) Edit-Text $Text "(?m)^([ \t]*MySiteHostLocation[ \t]*=[ \t]*)'https://sharepoint.contoso.com'" "{G1}'https://other.contoso.com'" }
      'mysite-quota-max'         = { param([string] $Text) Edit-Text $Text '(?m)^([ \t]*MaxDBSizeGB[ \t]*=[ \t]*)100\b' '{G1}1' }
      'mysite-quota-warning'     = { param([string] $Text) Edit-Text $Text '(?m)^([ \t]*QuotaWarningMB[ \t]*=[ \t]*)1843\b' '{G1}4096' }
      'mysite-site-max'          = { param([string] $Text) Edit-Text $Text '(?m)^([ \t]*)#[ \t]*MaximumSiteCount[ \t]*=[ \t]*50[ \t]*$' '{G1}MaximumSiteCount = 0' }
      'mysite-site-warning'      = {
        param([string] $Text)
        $Text = Edit-Text $Text '(?m)^([ \t]*)#[ \t]*MaximumSiteCount[ \t]*=[ \t]*50[ \t]*$' '{G1}MaximumSiteCount = 10'
        Edit-Text $Text '(?m)^([ \t]*)#[ \t]*WarningSiteCount[ \t]*=[ \t]*45[ \t]*$' '{G1}WarningSiteCount = 20'
      }
      'mysite-databases'         = { param([string] $Text) Edit-Text $Text '(?m)^([ \t]*)#[ \t]*NumberOfDatabases[ \t]*=[ \t]*10[ \t]*$' '{G1}NumberOfDatabases = 0' }
      'no-encryption-certificate' = { param([string] $Text) Edit-Text $Text '(?m)^[ \t]*(CertificateFile|Thumbprint)[ \t]*=.*\r?\n' '' }
      'webapp-auth-invalid'      = { param([string] $Text) Edit-Text $Text "(?m)^([ \t]*Authentication[ \t]*=[ \t]*)'NTLM'" "{G1}'Negotiate'" }
    }

    # The text of a node block of the psd1 ("@{ NodeName = '<name>' ... }" at the node indentation) is removed.
    function Remove-PsdNode {
      param([string] $Text, [string] $NodeName)
      return (Edit-Text $Text ("(?ms)^([ \t]*)@\{[ \t]*\n[ \t]*NodeName[ \t]*=[ \t]*'" + $NodeName + "'.*?\n\1\}[ \t]*\n") '')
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
      (Get-DecodedBlock -Resource $resources -Id '[SPSearchTopology]APPLICATION_SpsSvcSearchTopo').Contains('FirstPartitionDirectory = "F:\OfficeServer\Index"') | Should -BeTrue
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

  Context 'two-server farm (master with the ApplicationWithSearch role, no dedicated search node)' {
    BeforeAll {
      $folder = Invoke-SpsCompile -Name 'twoserver' -Transform {
        param([string] $Text)
        $Text = Remove-PsdNode -Text $Text -NodeName 'SCH1'
        Edit-Text $Text "(?m)^([ \t]*)SPServerRole[ \t]*=[ \t]*'Application'[ \t]*$" (
          "{G1}SPServerRole = 'ApplicationWithSearch'`n{G1}IsSrcAdmin = `$True`n{G1}IsSrcCrawl = `$True`n{G1}IsCntProc = `$True`n{G1}IsSrcAnalyt = `$True`n{G1}IsSrcQuery = `$True`n{G1}IsIndexPart = `$True")
      }
      $script:Two = Read-SpsMof -Folder $folder
    }

    It 'generates the MOF of the master, the web front end and Office Online Server only' {
      (($script:Two.Keys | Sort-Object) -join ',') | Should -Be 'APP1,OOS1,WFE1'
    }

    It 'gives the combined node the master and the search resources' {
      foreach ($id in $script:MasterIds + $script:SearchIds) { $script:Two['APP1'].Ids | Should -Contain $id }
      $farm = (Get-SpsResource -Mof $script:Two -NodeName 'APP1' -Id '[SPFarm]APPLICATION_SpsCreateSPFarm').Text
      Get-MofValue -Block $farm -Name 'ServerRole' | Should -Be 'ApplicationWithSearch'
    }

    It 'keeps the search resources off the web front end' {
      foreach ($id in $script:SearchIds) { $script:Two['WFE1'].Ids | Should -Not -Contain $id }
      foreach ($id in $script:JoinedIds) { $script:Two['WFE1'].Ids | Should -Contain $id }
    }

    It 'places every search component on the combined node, after the master completion (#52, #54)' {
      $topology = Get-SpsResource -Mof $script:Two -NodeName 'APP1' -Id '[SPSearchTopology]APPLICATION_SpsSvcSearchTopo'
      foreach ($component in 'Admin', 'Crawler', 'ContentProcessing', 'AnalyticsProcessing', 'QueryProcessing', 'IndexPartition') {
        $topology.Text | Should -Match ($component + '\s*=\s*\{\s*"APP1"\s*\}') -Because "$component must be placed on APP1"
      }
      $topology.Text | Should -Not -Match '"WFE1"|"OOS1"'
      $topology.DependsOn | Should -Contain '[SPSearchServiceApp]APPLICATION_SpsSvcAppSearchServiceApp'
      $app = Get-SpsResource -Mof $script:Two -NodeName 'APP1' -Id '[SPSearchServiceApp]APPLICATION_SpsSvcAppSearchServiceApp'
      $app.DependsOn | Should -Contain '[Log]APPLICATION_SPSMaster_Completed'
      $app.DependsOn | Should -Not -Contain '[Log]APPLICATION_SPSNoMaster_Completed'
    }

    It 'does not wait for secondary search nodes, there are none' {
      foreach ($nodeName in $script:Two.Keys) { $script:Two[$nodeName].Ids | Should -Not -Contain '[WaitForAll]PROCESS_SpsWaitForSearchNodesJoin' }
    }

    It 'has no DependsOn pointing to a resource missing from the MOF of <_>' -ForEach 'APP1', 'WFE1', 'OOS1' {
      $dangling = @(Get-DanglingDependsOn -Resource $script:Two[$_].Resources)
      $dangling.Count | Should -Be 0 -Because ('dangling DependsOn: ' + ($dangling -join ', '))
    }
  }

  Context 'Workflow Manager enabled (#112)' {
    BeforeAll {
      $folder = Invoke-SpsCompile -Name 'workflow' -Transform {
        param([string] $Text)
        Enable-SpsWorkflow -Text $Text
      }
      $script:Wf = Read-SpsMof -Folder $folder
    }

    It 'installs the Workflow Manager client from the share on every SharePoint node: <_>' -ForEach 'APP1', 'WFE1', 'SCH1' {
      $file = Get-SpsResource -Mof $script:Wf -NodeName $_ -Id '[File]APPLICATION_SpsWorkflowClientGetSources'
      Get-MofValue -Block $file.Text -Name 'SourcePath' | Should -Be ($script:Env.Share + '\SWM\BIN\sharepointworkflowmanagerclient_x64.msi')
      Get-MofValue -Block $file.Text -Name 'DestinationPath' | Should -Be 'F:\SoftwarePackages\SWM\BIN\sharepointworkflowmanagerclient_x64.msi'
      Get-MofValue -Block $file.Text -Name 'Ensure' | Should -Be 'Present'
      $msi = Get-SpsResource -Mof $script:Wf -NodeName $_ -Id '[MsiPackage]APPLICATION_SpsWorkflowClientInstall'
      Get-MofValue -Block $msi.Text -Name 'Path' | Should -Be (Get-MofValue -Block $file.Text -Name 'DestinationPath') -Because 'the MSI must be installed from the file that was copied'
      Get-MofValue -Block $msi.Text -Name 'Ensure' | Should -Be 'Present'
      $msi.DependsOn | Should -Contain '[File]APPLICATION_SpsWorkflowClientGetSources'
      Get-MofValue -Block $msi.Text -Name 'ProductId' | Should -Be '{CE257EBF-44F7-4CDD-8AB5-08DDE86FE024}'
      (Get-SpsResource -Mof $script:Wf -NodeName $_ -Id '[Log]APPLICATION_SpsWorkflowClient_Completed').DependsOn | Should -Contain '[MsiPackage]APPLICATION_SpsWorkflowClientInstall'
    }

    It 'generates the four node MOFs and installs no client on Office Online Server' {
      (($script:Wf.Keys | Sort-Object) -join ',') | Should -Be 'APP1,OOS1,SCH1,WFE1'
      foreach ($id in '[File]APPLICATION_SpsWorkflowClientGetSources', '[MsiPackage]APPLICATION_SpsWorkflowClientInstall', '[Log]APPLICATION_SpsWorkflowClient_Completed') {
        $script:Wf['OOS1'].Ids | Should -Not -Contain $id
      }
    }

    It 'makes the master wait for the SWM server and for the clients of the other nodes before registering the farm' {
      $swm = (Get-SpsResource -Mof $script:Wf -NodeName 'APP1' -Id '[WaitForAll]PROCESS_SpsWaitForWorkflowManagerFarm').Text
      Get-MofValue -Block $swm -Name 'ResourceName' | Should -Be '[Log]MIDDLEWARE_SWM_Completed'
      @(Get-MofValue -Block $swm -Name 'NodeName') -join ',' | Should -Be 'SWM1'
      $clients = (Get-SpsResource -Mof $script:Wf -NodeName 'APP1' -Id '[WaitForAll]PROCESS_SpsWaitForWorkflowClients').Text
      Get-MofValue -Block $clients -Name 'ResourceName' | Should -Be '[Log]APPLICATION_SpsWorkflowClient_Completed'
      (@(Get-MofValue -Block $clients -Name 'NodeName') | Sort-Object) -join ',' | Should -Be 'SCH1,WFE1'
      $service = Get-SpsResource -Mof $script:Wf -NodeName 'APP1' -Id '[SPWorkflowService]APPLICATION_SpsWorkflowService'
      foreach ($dependency in '[Log]APPLICATION_SPSMaster_Completed', '[Log]APPLICATION_SpsWorkflowClient_Completed',
        '[WaitForAll]PROCESS_SpsWaitForWorkflowManagerFarm', '[WaitForAll]PROCESS_SpsWaitForWorkflowClients') {
        $service.DependsOn | Should -Contain $dependency
      }
      Get-MofValue -Block $service.Text -Name 'WorkflowHostUri' | Should -Be 'https://sharepoint-workflow.contoso.com:12290'
      Get-MofValue -Block $service.Text -Name 'SPSiteUrl' | Should -Be 'https://sharepoint.contoso.com'
      Get-MofValue -Block $service.Text -Name 'AllowOAuthHttp' | Should -Be 'False'
      (Get-SpsResource -Mof $script:Wf -NodeName 'APP1' -Id '[Log]APPLICATION_SpsWorkflow_Completed').DependsOn | Should -Contain '[SPWorkflowService]APPLICATION_SpsWorkflowService'
    }

    It 'registers the farm on the master only: <_>' -ForEach 'WFE1', 'SCH1', 'OOS1' {
      foreach ($id in '[SPWorkflowService]APPLICATION_SpsWorkflowService', '[WaitForAll]PROCESS_SpsWaitForWorkflowManagerFarm', '[WaitForAll]PROCESS_SpsWaitForWorkflowClients') {
        $script:Wf[$_].Ids | Should -Not -Contain $id
      }
    }

    It 'has no DependsOn pointing to a resource missing from the MOF of <_>' -ForEach 'APP1', 'WFE1', 'SCH1', 'OOS1' {
      $dangling = @(Get-DanglingDependsOn -Resource $script:Wf[$_].Resources)
      $dangling.Count | Should -Be 0 -Because ('dangling DependsOn: ' + ($dangling -join ', '))
    }
  }

  Context 'Workflow Manager client update (#116)' {
    BeforeAll {
      $folder = Invoke-SpsCompile -Name 'workflow-update' -Transform {
        param([string] $Text)
        Set-SpsWorkflowPreviousClient -Text $Text -Value "@('{11111111-1111-1111-1111-111111111111}', '{22222222-2222-2222-2222-222222222222}')"
      }
      $script:WfUpdate = Read-SpsMof -Folder $folder
    }

    It 'uninstalls every previous client from the copied MSI before installing the new one: <_>' -ForEach 'APP1', 'WFE1', 'SCH1' {
      $install = Get-SpsResource -Mof $script:WfUpdate -NodeName $_ -Id '[MsiPackage]APPLICATION_SpsWorkflowClientInstall'
      $expected = @{ 1 = '{11111111-1111-1111-1111-111111111111}'; 2 = '{22222222-2222-2222-2222-222222222222}' }
      foreach ($index in 1, 2) {
        $remove = Get-SpsResource -Mof $script:WfUpdate -NodeName $_ -Id "[MsiPackage]APPLICATION_SpsWorkflowClientRemove$index"
        Get-MofValue -Block $remove.Text -Name 'Ensure' | Should -Be 'Absent'
        Get-MofValue -Block $remove.Text -Name 'ProductId' | Should -Be $expected[$index]
        Get-MofValue -Block $remove.Text -Name 'Path' | Should -Be (Get-MofValue -Block $install.Text -Name 'Path')
        $remove.DependsOn | Should -Contain '[File]APPLICATION_SpsWorkflowClientGetSources'
        $install.DependsOn | Should -Contain "[MsiPackage]APPLICATION_SpsWorkflowClientRemove$index"
      }
      Get-MofValue -Block $install.Text -Name 'Ensure' | Should -Be 'Present'
    }

    It 'adds no uninstall resource without a previous ProductId (shipped defaults)' {
      $script:Wf['APP1'].Ids | Should -Not -Contain '[MsiPackage]APPLICATION_SpsWorkflowClientRemove1'
    }

    It 'has no DependsOn pointing to a resource missing from the MOF of <_>' -ForEach 'APP1', 'WFE1', 'SCH1', 'OOS1' {
      $dangling = @(Get-DanglingDependsOn -Resource $script:WfUpdate[$_].Resources)
      $dangling.Count | Should -Be 0 -Because ('dangling DependsOn: ' + ($dangling -join ', '))
    }
  }

  Context 'SQL connection encryption Mandatory' {
    BeforeAll {
      $folder = Invoke-SpsCompile -Name 'sqlmandatory' -Transform {
        param([string] $Text)
        $Text = Edit-Text $Text "(?m)^([ \t]*DatabaseConnectionEncryption[ \t]*=[ \t]*)'Optional'" "{G1}'Mandatory'"
        Edit-Text $Text '(?m)^([ \t]*)#[ \t]*(?=DatabaseServerCertificateHostName[ \t]*=)' '{G1}'
      }
      $script:Sql = Read-SpsMof -Folder $folder
    }

    It 'applies the level and the certificate host name to the farm resource of <NodeName>' -ForEach @(
      @{ NodeName = 'APP1'; Id = '[SPFarm]APPLICATION_SpsCreateSPFarm' }
      @{ NodeName = 'WFE1'; Id = '[SPFarm]APPLICATION_SpsJoinSPFarm' }
      @{ NodeName = 'SCH1'; Id = '[SPFarm]APPLICATION_SpsJoinSPFarm' }
    ) {
      $block = (Get-SpsResource -Mof $script:Sql -NodeName $NodeName -Id $Id).Text
      Get-MofValue -Block $block -Name 'DatabaseConnectionEncryption' | Should -Be 'Mandatory'
      Get-MofValue -Block $block -Name 'DatabaseServerCertificateHostName' | Should -Be 'sql1.contoso.com'
    }
  }

  Context 'optional blocks removed or enabled (Central Administration over HTTP, no My Site, no Office Online Server, Edge allowlist)' {
    BeforeAll {
      $folder = Invoke-SpsCompile -Name 'options' -Transform {
        param([string] $Text)
        $Text = Edit-Text $Text "(?m)^([ \t]*CentralAdministrationUrl[ \t]*=[ \t]*)'[^']*'" "{G1}''"
        $Text = Edit-Text $Text "(?m)^([ \t]*CentralAdministrationPort[ \t]*=[ \t]*)'443'" "{G1}'8080'"
        $Text = Edit-Text $Text '(?m)^([ \t]*)MySite(?=[ \t]+=[ \t]*@\{)' '{G1}MySiteDisabled'
        $Text = Remove-PsdNode -Text $Text -NodeName 'OOS1'
        # Uncomment the EdgeAuthAllowlist example block.
        $inBlock = $false
        $found = $false
        $lines = foreach ($line in ($Text -split "`n")) {
          if ($line -match '^\s*#\s*EdgeAuthAllowlist\s*=\s*@\{\s*$') { $inBlock = $true; $found = $true }
          if ($inBlock) {
            if ($line -match '^\s*#\s*\}\s*$') { $inBlock = $false }
            $line -replace '^(\s*)#\s?', '$1'
          }
          else { $line }
        }
        if (-not $found) { throw 'The commented EdgeAuthAllowlist example was not found in CfgAppSps.psd1.' }
        if ($inBlock) { throw 'The closing "# }" of the commented EdgeAuthAllowlist example was not found in CfgAppSps.psd1.' }
        $lines -join "`n"
      }
      $script:Opt = Read-SpsMof -Folder $folder
    }

    It 'generates the MOF of the three SharePoint nodes only' {
      (($script:Opt.Keys | Sort-Object) -join ',') | Should -Be 'APP1,SCH1,WFE1'
    }

    It 'does not push any Office Online Server setting to the farm' {
      foreach ($nodeName in $script:Opt.Keys) {
        @($script:Opt[$nodeName].Ids | Where-Object { $_ -match 'OOS|OfficeOnline|WOPI' }).Count | Should -Be 0
      }
    }

    It 'serves Central Administration over HTTP on the configured port, without the certificate binding' {
      $resources = $script:Opt['APP1'].Resources
      $script:Opt['APP1'].Ids | Should -Not -Contain '[Script]APPLICATION_SpsBindCentralAdminCertificate'
      $farm = ($resources | Where-Object { $_.Id -eq '[SPFarm]APPLICATION_SpsCreateSPFarm' }).Text
      Get-MofValue -Block $farm -Name 'RunCentralAdmin' | Should -Be 'True'
      Get-MofValue -Block $farm -Name 'CentralAdministrationPort' | Should -Be '8080'
      Get-MofValue -Block $farm -Name 'CentralAdministrationUrl' | Should -BeNullOrEmpty
      $email = ($resources | Where-Object { $_.Id -eq '[SPOutgoingEmailSettings]APPLICATION_OutgoingEmailCA' }).Text
      Get-MofValue -Block $email -Name 'WebAppUrl' | Should -Be 'http://APP1:8080'
    }

    It 'does not create the My Site quota template and personal-site content databases, but keeps the My Site host' {
      $ids = $script:Opt['APP1'].Ids
      $ids | Should -Not -Contain '[SPQuotaTemplate]APPLICATION_SpsMySiteQuotaTemplate'
      @($ids | Where-Object { $_ -like '*APPLICATION_SpsMySiteContentDB_*' }).Count | Should -Be 0
      $ids | Should -Contain '[SPSite]APPLICATION_SpsWebAppSite_MySiteHost'
    }

    It 'writes the Edge allowlist on every node and completes after it: <_>' -ForEach 'APP1', 'WFE1', 'SCH1' {
      $registry = Get-SpsResource -Mof $script:Opt -NodeName $_ -Id '[Registry]SYSTEM_SPSAuthServerAllowList'
      Get-MofValue -Block $registry.Text -Name 'Key' | Should -Be 'HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Edge'
      Get-MofValue -Block $registry.Text -Name 'ValueName' | Should -Be 'AuthServerAllowlist'
      Get-MofValue -Block $registry.Text -Name 'ValueType' | Should -Be 'String'
      Get-MofValue -Block $registry.Text -Name 'Ensure' | Should -Be 'Present'
      @(Get-MofValue -Block $registry.Text -Name 'ValueData') -join ',' | Should -Be '*.contoso.com'
      (Get-SpsResource -Mof $script:Opt -NodeName $_ -Id '[Log]SYSTEM_AllNodes_Completed').DependsOn | Should -Contain '[Registry]SYSTEM_SPSAuthServerAllowList'
    }

    It 'has no DependsOn pointing to a resource missing from the MOF of <_>' -ForEach 'APP1', 'WFE1', 'SCH1' {
      $dangling = @(Get-DanglingDependsOn -Resource $script:Opt[$_].Resources)
      $dangling.Count | Should -Be 0 -Because ('dangling DependsOn: ' + ($dangling -join ', '))
    }
  }

  Context 'Kerberos web application (#138)' {
    BeforeAll {
      $folder = Invoke-SpsCompile -Name 'kerberos' -Transform {
        param([string] $Text)
        Edit-Text $Text "(?m)^([ \t]*Authentication[ \t]*=[ \t]*)'NTLM'" "{G1}'Kerberos'"
      }
      $script:Krb = Read-SpsMof -Folder $folder
    }

    It 'configures the Windows authentication of the Default zone with Kerberos after the web application is created' {
      $auth = Get-SpsResource -Mof $script:Krb -NodeName 'APP1' -Id '[SPWebAppAuthentication]APPLICATION_SpsWebApplicationKerberos_SharePoint'
      $auth | Should -Not -BeNullOrEmpty
      Get-MofValue -Block $auth.Text -Name 'WebAppUrl' | Should -Be 'https://sharepoint.contoso.com'
      $auth.DependsOn | Should -Contain '[SPWebApplication]APPLICATION_SpsWebApplication_SharePoint'
      @(Get-SpsAuthenticationMode -MofText $script:Krb['APP1'].Text -Block $auth.Text) | Should -Be @('WindowsAuthentication/Kerberos')
      $script:Krb['APP1'].Ids | Should -Not -Contain '[SPWebAppAuthentication]APPLICATION_SpsWebApplicationFBA_SharePoint'
    }

    It 'keeps the shared application pool account and the certificate (SNI) binding of the web application' {
      $web = (Get-SpsResource -Mof $script:Krb -NodeName 'APP1' -Id '[SPWebApplication]APPLICATION_SpsWebApplication_SharePoint').Text
      Get-MofValue -Block $web -Name 'ApplicationPoolAccount' | Should -Be 'CONTOSO\svcspsiisapp'
      Get-MofValue -Block $web -Name 'CertificateThumbprint' | Should -Be $script:Env.Thumbprint['SharePoint']
      Get-MofValue -Block $web -Name 'UseServerNameIndication' | Should -Be 'True'
      Get-MofValue -Block $web -Name 'HostHeader' | Should -Be 'sharepoint.contoso.com'
    }

    It 'makes IIS decrypt the Kerberos tickets with the application pool identity on every SharePoint node: <_>' -ForEach 'APP1', 'WFE1', 'SCH1' {
      $property = Get-SpsResource -Mof $script:Krb -NodeName $_ -Id '[WebConfigProperty]MIDDLEWARE_IIS-WindowsAuthUseAppPoolCredentials'
      $property | Should -Not -BeNullOrEmpty
      Get-MofValue -Block $property.Text -Name 'WebsitePath' | Should -Be 'MACHINE/WEBROOT/APPHOST'
      Get-MofValue -Block $property.Text -Name 'Filter' | Should -Be 'system.webServer/security/authentication/windowsAuthentication'
      Get-MofValue -Block $property.Text -Name 'PropertyName' | Should -Be 'useAppPoolCredentials'
      Get-MofValue -Block $property.Text -Name 'Value' | Should -Be 'True'
      Get-MofValue -Block $property.Text -Name 'Ensure' | Should -Be 'Present'
      $property.DependsOn | Should -Contain '[SPInstallPrereqs]APPLICATION_SpsInstallPrereqs'
    }

    It 'leaves Office Online Server and the SharePoint-only resources of the farm unchanged' {
      $script:Krb['OOS1'].Ids | Should -Not -Contain '[WebConfigProperty]MIDDLEWARE_IIS-WindowsAuthUseAppPoolCredentials'
      (($script:Krb.Keys | Sort-Object) -join ',') | Should -Be 'APP1,OOS1,SCH1,WFE1'
    }

    It 'has no DependsOn pointing to a resource missing from the MOF of <_>' -ForEach 'APP1', 'WFE1', 'SCH1', 'OOS1' {
      $dangling = @(Get-DanglingDependsOn -Resource $script:Krb[$_].Resources)
      $dangling.Count | Should -Be 0 -Because ('dangling DependsOn: ' + ($dangling -join ', '))
    }
  }

  Context 'Forms Based Authentication follows the Windows authentication of the web application (#138)' {
    BeforeAll {
      $script:FbaNtlm = Read-SpsMof -Folder (Invoke-SpsCompile -Name 'fba-ntlm' -Transform {
          param([string] $Text)
          Edit-Text $Text "(?m)^([ \t]*)(?=Authentication[ \t]*=[ \t]*'NTLM')" ('{G1}FormsAuth = $true' + "`n" + '{G1}')
        })
      $script:FbaKerberos = Read-SpsMof -Folder (Invoke-SpsCompile -Name 'fba-kerberos' -Transform {
          param([string] $Text)
          $Text = Edit-Text $Text "(?m)^([ \t]*)(?=Authentication[ \t]*=[ \t]*'NTLM')" ('{G1}FormsAuth = $true' + "`n" + '{G1}')
          Edit-Text $Text "(?m)^([ \t]*Authentication[ \t]*=[ \t]*)'NTLM'" "{G1}'Kerberos'"
        })
    }

    It 'keeps NTLM next to FBA when the web application is not opted in' {
      $auth = Get-SpsResource -Mof $script:FbaNtlm -NodeName 'APP1' -Id '[SPWebAppAuthentication]APPLICATION_SpsWebApplicationFBA_SharePoint'
      (@(Get-SpsAuthenticationMode -MofText $script:FbaNtlm['APP1'].Text -Block $auth.Text) | Sort-Object) -join ',' | Should -Be 'FBA/,WindowsAuthentication/NTLM'
      $script:FbaNtlm['APP1'].Ids | Should -Not -Contain '[WebConfigProperty]MIDDLEWARE_IIS-WindowsAuthUseAppPoolCredentials'
    }

    It 'uses Kerberos next to FBA in one resource when the web application is opted in' {
      $auth = Get-SpsResource -Mof $script:FbaKerberos -NodeName 'APP1' -Id '[SPWebAppAuthentication]APPLICATION_SpsWebApplicationFBA_SharePoint'
      (@(Get-SpsAuthenticationMode -MofText $script:FbaKerberos['APP1'].Text -Block $auth.Text) | Sort-Object) -join ',' | Should -Be 'FBA/,WindowsAuthentication/Kerberos'
      $script:FbaKerberos['APP1'].Ids | Should -Not -Contain '[SPWebAppAuthentication]APPLICATION_SpsWebApplicationKerberos_SharePoint' -Because 'SPWebAppAuthentication has one resource per web application'
      $script:FbaKerberos['APP1'].Ids | Should -Contain '[WebConfigProperty]MIDDLEWARE_IIS-WindowsAuthUseAppPoolCredentials'
    }
  }

  Context 'invalid configurations stop the compilation' {
    It 'fails on <Title> and names the setting, without leaving a node MOF' -ForEach $invalidConfigurations {
      $script:InvalidTransforms.ContainsKey($Id) | Should -BeTrue -Because "the transform of '$Id' is missing"
      $result = Invoke-SpsFailure -Name ('invalid-' + $Id) -Transform $script:InvalidTransforms[$Id]
      $result.Threw | Should -BeTrue -Because 'the compilation must not succeed'
      $result.Message | Should -BeLike $Message
      $result.MofCount | Should -Be 0 -Because 'a failed compilation must not leave a node MOF to publish'
    }

    It 'fails when the configuration file is missing' {
      $missing = Join-Path $script:Env.Work 'missing-config.psd1'
      $out = Join-Path $script:Env.Work 'MOF-missing-config'
      { & $script:ConfigScript -inputFile $missing -secretsFile $script:Env.SecretsPath -OutputPath $out *>$null } |
        Should -Throw -ExpectedMessage 'Missing *missing-config.psd1'
      $out | Should -Not -Exist
    }

    It 'fails when the secrets file is missing' {
      $configFile = New-CompileConfigFile -Environment $script:Env -ConfigPath $script:ConfigData -Name 'config-for-missing-secrets'
      $missing = Join-Path $script:Env.Work 'no-such-secrets.psd1'
      $missing | Should -Not -Exist
      $out = Join-Path $script:Env.Work 'MOF-missing-secrets'
      { & $script:ConfigScript -inputFile $configFile -secretsFile $missing -OutputPath $out *>$null } |
        Should -Throw -ExpectedMessage 'Missing *no-such-secrets.psd1'
      $out | Should -Not -Exist
    }
  }
}
