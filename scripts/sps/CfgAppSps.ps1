<#
  ---------------------------------------------------------------------------------
  The sample scripts are not supported under any Microsoft standard support
  program or service. The sample scripts are provided AS IS without warranty
  of any kind. Microsoft further disclaims all implied warranties including,
  without limitation, any implied warranties of merchantability or of fitness for
  a particular purpose. The entire risk arising out of the use or performance of
  the sample scripts and documentation remains with you. In no event shall
  Microsoft, its authors, or anyone else involved in the creation, production, or
  delivery of the scripts be liable for any damages whatsoever (including,
  without limitation, damages for loss of business profits, business interruption,
  loss of business information, or other pecuniary loss) arising out of the use
  of or inability to use the sample scripts or documentation, even if Microsoft
  has been advised of the possibility of such damages
  ---------------------------------------------------------------------------------
#>
#Requires -Version 5.1
#Requires -RunAsAdministrator
<#
  .SYNOPSIS
  Compiles the SharePoint Server Subscription Edition DSC configuration: SharePoint
  farm provisioning (binaries + language packs + cumulative updates), service
  applications, web applications, search topology, and the co-located Office
  Online Server farm used for in-browser document rendering.

  .DESCRIPTION
  Imports node + non-node data from a .psd1 file and secret material from
  Secrets.psd1, then compiles MOF files for every node defined in AllNodes.
  The script is idempotent: re-running it simply regenerates the MOFs in
  the output directory and refreshes the checksums.

  .PARAMETER inputFile
  Full path to the ConfigurationData .psd1. Defaults to CfgAppSps.psd1 in
  the same directory as the script.

  .PARAMETER secretsFile
  Full path to the Secrets.psd1. Defaults to ..\Secrets.psd1 relative to
  the script directory.

  .PARAMETER OutputPath
  Directory where the compiled MOF files (and checksums) are written.
  Defaults to <scriptDir>\MOF. The directory is created if missing.

  .EXAMPLE
  .\CfgAppSps.ps1

  .EXAMPLE
  .\CfgAppSps.ps1 -inputFile .\CfgAppSps.psd1 -secretsFile ..\Secrets.psd1 -OutputPath C:\DSC\MOF

  .NOTES
  Project : SPSConfigKit
  Requires: PowerShell 5.1, RunAsAdministrator, and the DSC modules listed in the Import-DscResource calls below.
#>

[CmdletBinding()]
param(
  [Parameter()]
  [System.String]
  $inputFile,

  [Parameter()]
  [System.String]
  $secretsFile,

  [Parameter()]
  [System.String]
  $OutputPath
)

try {
  #Resolve a reliable base path even when $PSScriptRoot is empty (for example when executed interactively)
  [System.String]$scriptBasePath = if (-not [string]::IsNullOrWhiteSpace($PSScriptRoot)) {
    $PSScriptRoot
  }
  elseif ($MyInvocation.MyCommand.Path) {
    Split-Path -Path $MyInvocation.MyCommand.Path -Parent
  }
  else {
    (Get-Location).Path
  }

  #Import configuration data from the specified .psd1 file
  if ([string]::IsNullOrWhiteSpace($inputFile)) {
    Write-Host 'No input file provided. Try to use CfgAppSps.psd1 in the same directory as the script.'
    $inputFile = Join-Path -Path $scriptBasePath -ChildPath 'CfgAppSps.psd1'
  }
  if (Test-Path $inputFile) {
    Write-Host "Importing configuration data from $inputFile"
    $configurationData = Import-PowerShellDataFile -Path $inputFile
  }
  else {
    throw "Missing $inputFile"
  }

  # DRY: derive certificate paths from the single share root (NonNodeData.SourcePath)
  # + each entry's CerFileName / PfxFileName, so the share host is defined only once.
  # An explicit CertPath / PfxPath on an entry is still honoured (backward compatible).
  $certSourcePath = $configurationData.NonNodeData.SourcePath
  if ($configurationData.NonNodeData.ADC -and $configurationData.NonNodeData.ADC.certificates) {
    foreach ($cert in $configurationData.NonNodeData.ADC.certificates) {
      $certRoot = $certSourcePath.TrimEnd('\\')
      if ([string]::IsNullOrWhiteSpace($cert.CertPath) -and -not [string]::IsNullOrWhiteSpace($cert.CerFileName)) {
        $cert.CertPath = '{0}\{1}' -f $certRoot, $cert.CerFileName
      }
      if ([string]::IsNullOrWhiteSpace($cert.PfxPath) -and -not [string]::IsNullOrWhiteSpace($cert.PfxFileName)) {
        $cert.PfxPath = '{0}\{1}' -f $certRoot, $cert.PfxFileName
      }
    }
  }

  # DRY: derive the semantic Drives hashtable (Data/Logs/Temp -> letter) from the
  # authoritative NonNodeData.Disks list, so a drive letter is declared only once.
  # Temp falls back to the Data drive when no dedicated Temp disk is declared.
  if ($configurationData.NonNodeData.Disks) {
    $byType = @{}
    foreach ($disk in $configurationData.NonNodeData.Disks) {
      if (-not [string]::IsNullOrWhiteSpace($disk.Type) -and -not [string]::IsNullOrWhiteSpace($disk.Letter)) {
        $byType[$disk.Type] = ($disk.Letter.TrimEnd(':')) + ':'
      }
    }
    $drives = @{}
    if ($byType.Data) { $drives.Data = $byType.Data }
    if ($byType.Logs) { $drives.Logs = $byType.Logs }
    $drives.Temp = if ($byType.Temp) { $byType.Temp } elseif ($byType.Data) { $byType.Data } else { $null }
    $configurationData.NonNodeData.Drives = $drives
  }

  if ([string]::IsNullOrWhiteSpace($secretsFile)) {
    Write-Host 'No secrets file provided. Try to use Secrets.psd1 in the parent directory of the script.'
    $secretsFile = Join-Path -Path (Split-Path -Path $scriptBasePath -Parent) -ChildPath 'Secrets.psd1'
  }
  if (Test-Path $secretsFile) {
    Write-Host "Importing secrets data from $secretsFile"
    $secretsData = Import-PowerShellDataFile -Path $secretsFile
    #Initialize each secret as a variable
    $serviceAccounts = $secretsData.serviceAccounts
    foreach ($serviceAccount in $serviceAccounts) {
      $username = $serviceAccount.UserName
      $password = ConvertTo-SecureString $serviceAccount.Password -AsPlainText -Force
      $credential = New-Object -TypeName System.Management.Automation.PSCredential `
        -ArgumentList $username, $password
      New-Variable -Name $serviceAccount.Name -Value $credential -Force
    }
  }
  else {
    throw "Missing $secretsFile"
  }

  #Initialization of the output path for the generated MOF files.
  #Honour the -OutputPath parameter when supplied; otherwise default to <scriptDir>\MOF.
  if ([string]::IsNullOrWhiteSpace($OutputPath)) {
    $mofOutputPath = Join-Path -Path $scriptBasePath -ChildPath 'MOF'
  }
  else {
    $mofOutputPath = $OutputPath
  }
  if (-not (Test-Path -Path $mofOutputPath)) {
    New-Item -Path $mofOutputPath -ItemType Directory | Out-Null
  }

  # String-only join for paths of the target node: Join-Path throws when the drive of the path
  # does not exist on the machine that compiles the MOF (a workstation or a build agent).
  function Join-NodePath {
    param
    (
      [parameter(Mandatory = $true)]
      [System.String]
      $Path,

      [parameter(Mandatory = $true)]
      [System.String]
      $ChildPath
    )
    return ('{0}\{1}' -f $Path.TrimEnd('\', '/'), $ChildPath.TrimStart('\', '/'))
  }

  function Get-CertThumbprint() {
    param
    (
      [parameter(Mandatory = $true)]
      [System.String]
      $CertPath
    )
    try {
      $certObject = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2
      $certObject.Import($CertPath, "", 'DefaultKeySet')
      $item = Get-Item $CertPath
      return @{
        Error      = $false
        Thumbprint = $certObject.Thumbprint
        BaseName   = $item.BaseName
      }
    }
    catch {
      Write-Warning $_.Exception.Message
      Write-Warning "$CertPath was not found"
      return @{
        Error      = $true
        Thumbprint = "0000000000000000000000000000000000000000"
        BaseName   = "ERROR"
      }
    }
  }

  function Resolve-ProductPaths() {
    <#
      .SYNOPSIS
      Resolves installation-media source/destination paths for a product (SharePoint, OOS, ...)
      with sensible defaults, so customers with non-standard file hierarchies can override any
      level without forking the configuration script.

      Resolution rules (all overrides are optional):
        Source           = $ProductConfig.SourcePath       ?? Join-NodePath $SourceRoot      $DefaultSubFolder
        Destination      = $ProductConfig.DestinationPath  ?? Join-NodePath $DestinationRoot $DefaultSubFolder
        Binaries         = Join-NodePath $Destination ($ProductConfig.Subfolders.Binaries         ?? 'BIN')
        LanguagePack     = Join-NodePath $Destination ($ProductConfig.Subfolders.LanguagePack     ?? 'LP')
        CumulativeUpdate = Join-NodePath $Destination ($ProductConfig.Subfolders.CumulativeUpdate ?? 'CU')
    #>
    param
    (
      [parameter(Mandatory = $true)] [hashtable] $ProductConfig,
      [parameter(Mandatory = $true)] [System.String] $SourceRoot,
      [parameter(Mandatory = $true)] [System.String] $DestinationRoot,
      [parameter(Mandatory = $true)] [System.String] $DefaultSubFolder
    )
    $source = if ($ProductConfig.SourcePath) { $ProductConfig.SourcePath } else { Join-NodePath $SourceRoot $DefaultSubFolder }
    $dest = if ($ProductConfig.DestinationPath) { $ProductConfig.DestinationPath } else { Join-NodePath $DestinationRoot $DefaultSubFolder }
    $subs = if ($ProductConfig.Subfolders) { $ProductConfig.Subfolders } else { @{} }
    $binSub = if ($subs.Binaries) { $subs.Binaries } else { 'BIN' }
    $lpSub = if ($subs.LanguagePack) { $subs.LanguagePack } else { 'LP' }
    $cuSub = if ($subs.CumulativeUpdate) { $subs.CumulativeUpdate } else { 'CU' }
    return @{
      Source           = $source
      Destination      = $dest
      Binaries         = (Join-NodePath $dest $binSub)
      LanguagePack     = (Join-NodePath $dest $lpSub)
      CumulativeUpdate = (Join-NodePath $dest $cuSub)
    }
  }

  # Resource blocks shared by every configuration (scripts/common), dot-sourced inside the Node block.
  $systemFirewallResources = Join-Path -Path (Join-Path -Path (Split-Path -Path $scriptBasePath -Parent) -ChildPath 'common') -ChildPath 'SystemFirewall.Resources.ps1'

  Configuration CfgAppSps {
    # NOTE: Module versions below MUST stay in sync with
    #       scripts/init/Initialize-DscNode.psd1 (Modules table).
    #Import the required DSC resources
    Import-DscResource -ModuleName CertificateDsc -ModuleVersion 6.0.0
    Import-DscResource -ModuleName NetworkingDsc -ModuleVersion 9.1.0
    Import-DscResource -ModuleName OfficeOnlineServerDsc -ModuleVersion 1.5.0
    Import-DscResource -ModuleName PSDscResources -ModuleVersion 2.12.0.0
    Import-DscResource -ModuleName SharePointDsc -ModuleVersion 5.7.1
    Import-DscResource -ModuleName SqlServerDsc -ModuleVersion 17.5.1
    Import-DscResource -ModuleName WebAdministrationDsc -ModuleVersion 4.2.1
    Import-DscResource -ModuleName xCredSSP -ModuleVersion 1.4.0
    
    #Initialize Master and Search Master variables based on the roles defined in the configuration data
    $SPSMaster = $AllNodes.Where{ $_.IsSPSServer -and $_.IsMaster }.NodeName
    $SPSSearchMaster = ($AllNodes.Where{ $_.IsSPSServer -and $_.SPServerRole -in @('Search', 'ApplicationWithSearch') } | Select-Object -First 1).NodeName

    # Distributed Cache: the ordered list of cache nodes (IsAFCache) is passed to every
    # SPDistributedCacheService as ServerProvisionOrder so SharePointDsc serialises provisioning
    # (each node waits for the previous cache host to be Online before it runs Add + the farm-wide
    # stop/resize/start). MinRole does NOT auto-start the Distributed Cache on secondary nodes, so
    # each cache node must provision its own instance — without ordering they race on the 30-minute
    # stop/start waits and leave the cluster half-provisioned (#75).
    $dcServers = @($AllNodes.Where{ $_.IsAFCache }.NodeName)

    # Detect whether the farm actually declares an Office Online Server node. When no node
    # carries the IsOOSServer role the OOS install Node block compiles nothing, so the
    # SharePoint side must NOT push the OOS trust / WOPI binding / suppression settings
    # (they reference NonNodeData.OOS and the OfficeOnlineCert that an OOS-less farm may
    # legitimately omit). Mirrors the IsOOSServer gating of the OOS install Node block.
    $hasOOSNode = @($AllNodes.Where{ $_.IsOOSServer }).Count -gt 0

    $swmWorkflow = $ConfigurationData.NonNodeData.SharePoint.Workflow
    $hasWorkflow = [bool]($swmWorkflow -and $swmWorkflow.Enabled)
    $workflowNodes = if ($hasWorkflow) { @($SPSMaster) } else { @() }
    $spsNonMasterNodes = @($AllNodes.Where{ $_.IsSPSServer -and (-not $_.IsMaster) }.NodeName)

    # SharePoint <-> SQL connection encryption level applied to the SPFarm resource.
    # SharePoint Subscription Edition 25H1+ (and mandatory from the 2025-08 PU) requires
    # DatabaseConnectionEncryption to be set on SPFarm; valid values are Optional / Mandatory
    # / Strict. Driven by NonNodeData.SQL.DatabaseConnectionEncryption so a customer can raise
    # it to Mandatory / Strict (both validate the SQL certificate chain — see the SQL cert
    # imported into LocalMachine\Root below). Defaults to 'Optional' (encrypts when the SQL
    # server forces it, without certificate validation).
    $sqlDbConnectionEncryption = if ($ConfigurationData.NonNodeData.SQL -and $ConfigurationData.NonNodeData.SQL.DatabaseConnectionEncryption) {
      $ConfigurationData.NonNodeData.SQL.DatabaseConnectionEncryption
    }
    else {
      'Optional'
    }
    $validDbEncryptionLevels = @('Optional', 'Mandatory', 'Strict')
    if ($sqlDbConnectionEncryption -notin $validDbEncryptionLevels) {
      throw ("NonNodeData.SQL.DatabaseConnectionEncryption '{0}' is invalid. Valid values: {1}." -f $sqlDbConnectionEncryption, ($validDbEncryptionLevels -join ', '))
    }
    # Host name used to validate the SQL certificate when the level is Mandatory / Strict.
    # SharePoint validates the certificate against the connection name; this kit connects
    # through a SQL alias that does not match the SQL certificate SAN, so a name from the SAN
    # (e.g. the SQL server FQDN) must be supplied. Empty for the default 'Optional' level
    # (no validation). SharePointDsc's MSFT_SPFarm decorates DatabaseServerCertificateHostName
    # with [ValidateNotNullOrEmpty()], so the property must be OMITTED from the SPFarm resource
    # when unused — passing an empty string fails MOF compilation. The SPFarm blocks below add
    # it to the property hashtable only when $sqlDbCertHostName is non-empty (see splatting).
    $sqlDbCertHostName = if ($ConfigurationData.NonNodeData.SQL -and $ConfigurationData.NonNodeData.SQL.DatabaseServerCertificateHostName) {
      $ConfigurationData.NonNodeData.SQL.DatabaseServerCertificateHostName
    }
    else {
      ''
    }
    # Fail-fast: Mandatory / Strict validate the certificate host name, so they require a
    # DatabaseServerCertificateHostName (the SQL alias never matches the certificate SAN).
    if ($sqlDbConnectionEncryption -in @('Mandatory', 'Strict') -and [string]::IsNullOrWhiteSpace($sqlDbCertHostName)) {
      throw ("NonNodeData.SQL.DatabaseConnectionEncryption '{0}' requires NonNodeData.SQL.DatabaseServerCertificateHostName to be set to a name present in the SQL certificate SAN (the SQL alias does not match it)." -f $sqlDbConnectionEncryption)
    }
    # NOTE: DatabaseConnectionEncryption is honoured only when the configuration database is
    # first created / joined (SPFarm does not test it for drift), so raising the level on an
    # already-joined farm has no effect until the farm is rebuilt.

    # Fail-fast guard: NonNodeData.OOS.AllServers feeds the Servers list of the OOS CU
    # install (OfficeOnlineServerProductUpdate). Every node carrying the IsOOSServer role
    # must appear in that list, otherwise the cumulative update is applied to an incomplete
    # set of machines while the farm still reports those nodes. Only validated when the farm
    # declares an OOS node (an OOS-less farm has no AllServers contract to honour).
    if ($hasOOSNode) {
      $oosNodeNames = @($AllNodes.Where{ $_.IsOOSServer }.NodeName)
      $oosAllServers = @($ConfigurationData.NonNodeData.OOS.AllServers)
      $missingOOSServers = @($oosNodeNames | Where-Object { $_ -notin $oosAllServers })
      if ($missingOOSServers.Count -gt 0) {
        throw ("NonNodeData.OOS.AllServers is missing IsOOSServer node(s): {0}. " -f ($missingOOSServers -join ', ') +
          "AllServers must list every Office Online Server node so the CU install targets the whole set. " +
          ("Declared OOS nodes: {0}. AllServers: {1}." -f ($oosNodeNames -join ', '), ($oosAllServers -join ', ')))
      }
    }

    if ($hasWorkflow) {
      $missingWorkflowSettings = @('ServerName', 'HostUri', 'SiteUrl', 'ClientFileName', 'ClientProductId') | Where-Object { [string]::IsNullOrWhiteSpace($swmWorkflow[$_]) }
      if ($missingWorkflowSettings.Count -gt 0) {
        throw ("NonNodeData.SharePoint.Workflow is enabled but these settings are missing: {0}." -f ($missingWorkflowSettings -join ', '))
      }
      if ($swmWorkflow.HostUri -like 'http://*' -and -not $swmWorkflow.AllowOAuthHttp) {
        throw 'NonNodeData.SharePoint.Workflow.HostUri uses http: set AllowOAuthHttp to $true, or use https.'
      }
      $wfPreviousClientProductIds = @($swmWorkflow.ClientPreviousProductIds | Where-Object { $null -ne $_ })
      $invalidPreviousProductIds = @($wfPreviousClientProductIds | Where-Object { $_ -notmatch '^\{[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}\}$' })
      if ($invalidPreviousProductIds.Count -gt 0) {
        throw ("NonNodeData.SharePoint.Workflow.ClientPreviousProductIds must be MSI ProductIds in the form {{GUID}}: invalid value(s): '{0}'." -f ($invalidPreviousProductIds -join "', '"))
      }
      if ($wfPreviousClientProductIds -contains $swmWorkflow.ClientProductId) {
        throw 'NonNodeData.SharePoint.Workflow.ClientPreviousProductIds must not contain ClientProductId: the client to install would be uninstalled.'
      }
    }

    # Authentication of the Default zone of each web application (#138). Opt-in per web application
    # with WebApplications[*].Authentication = 'NTLM' | 'Kerberos'; NTLM is the default (omitted or empty)
    # so an existing farm keeps its behaviour. Kerberos needs the HTTP/<host> SPNs on the IISAPP account:
    # CfgAppPdc registers them (it is the only configuration that does, nothing is checked here).
    $validWebAppAuthentications = @('NTLM', 'Kerberos')
    $spWebAppAuthentication = @{}
    foreach ($spWebAppToCheck in @($ConfigurationData.NonNodeData.SharePoint.WebApplications)) {
      if ($null -eq $spWebAppToCheck) { continue }
      $spWebAppAuth = if ([string]::IsNullOrWhiteSpace($spWebAppToCheck.Authentication)) { 'NTLM' } else { "$($spWebAppToCheck.Authentication)".Trim() }
      if ($spWebAppAuth -notin $validWebAppAuthentications) {
        throw ("NonNodeData.SharePoint.WebApplications '{0}': Authentication '{1}' is invalid. Valid values: {2}." -f $spWebAppToCheck.Name, $spWebAppAuth, ($validWebAppAuthentications -join ', '))
      }
      # -notin is case-insensitive: keep the canonical spelling of the accepted value.
      $spWebAppAuthentication[$spWebAppToCheck.Name] = $validWebAppAuthentications | Where-Object { $_ -eq $spWebAppAuth }
    }
    $hasKerberosWebApp = @($spWebAppAuthentication.Values | Where-Object { $_ -eq 'Kerberos' }).Count -gt 0

    #For All servers
    Node $AllNodes.Nodename {
      #Set the Local Configuration Manager
      LocalConfigurationManager {
        ConfigurationMode  = 'ApplyOnly'
        RebootNodeIfNeeded = $true
        # Certificate the LCM uses to decrypt the encrypted credentials in this
        # node's MOF. $Node.Thumbprint is injected into the wildcard block by
        # Initialize-DscEncryption.ps1; without it the LCM cannot process an
        # encrypted MOF ("LCM is not configured with a certificate").
        CertificateID      = $Node.Thumbprint
      }

      #Create the SoftwarePackages folder
      File APPLICATION_SpsAddSoftwarePackages {
        Ensure          = 'Present'
        Type            = 'Directory'
        DestinationPath = "$($ConfigurationData.NonNodeData.Drives.Data)\SoftwarePackages"
      }
      #Stop unnecessary Windows Services
      Service SYSTEM_SvcSpoolerManualStopped {
        Name        = 'Spooler'
        StartupType = 'Manual'
        State       = 'Stopped'
      }
      Service SYSTEM_SvcAudioSrvManualStopped {
        Name        = 'AudioSrv'
        StartupType = 'Manual'
        State       = 'Stopped'
      }
      Service SYSTEM_SvcTWerSvcDisableStopped {
        Name        = 'WerSvc'
        StartupType = 'Disabled'
        State       = 'Stopped'
      }
      #Enable Windows Firewall File And Printer Sharing and Remote Event Log Management
      #(Firewall resources SYSTEM_FileAndPrinterSharing_* and SYSTEM_RemoteEventLogManagement_*, defined once in scripts/common)
      . $systemFirewallResources
      #Install the Remote Server Administration Tools for Active Directory Domain Services Tools
      WindowsFeature SYSTEM_ADS_Feature_RSAT-AD-Tools {
        Name                 = 'RSAT-AD-Tools'
        IncludeAllSubFeature = $true
        Ensure               = 'Present'
      }
      #Set the Edge AuthServerAllowlist registry key (optional, opt-in).
      # HKLM\SOFTWARE\Policies\Microsoft\Edge\AuthServerAllowlist is a browser Integrated
      # Windows Auth policy, normally owned centrally by GPO / Intune. It is only written when
      # NonNodeData.SharePoint.EdgeAuthAllowlist.Enabled is $true; otherwise the resource is
      # omitted so your domain policy stays authoritative. Hosts defaults to *<DomainName>*
      # (every host in the domain) when the block does not list explicit patterns.
      $edgeAuth = $ConfigurationData.NonNodeData.SharePoint.EdgeAuthAllowlist
      if ($edgeAuth -and $edgeAuth.Enabled) {
        $edgeAuthHosts = if ($edgeAuth.Hosts -and @($edgeAuth.Hosts).Count -gt 0) {
          @($edgeAuth.Hosts)
        }
        else {
          @("*$($ConfigurationData.NonNodeData.DomainName)*")
        }
        Registry SYSTEM_SPSAuthServerAllowList {
          Key       = 'HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Edge'
          ValueName = 'AuthServerAllowlist'
          ValueType = 'String'
          ValueData = ($edgeAuthHosts -join ',')
          # Overwrite an existing value (e.g. one already set by GPO) instead of erroring.
          Force     = $true
          Ensure    = 'Present'
        }
      }
      # Log the progress of the configuration application. The DependsOn points at the Edge
      # allowlist registry resource only when it is emitted; otherwise it chains off the last
      # unconditional resource so the MOF still compiles when the allowlist is omitted.
      $allNodesCompletedDependsOn = if ($edgeAuth -and $edgeAuth.Enabled) {
        '[Registry]SYSTEM_SPSAuthServerAllowList'
      }
      else {
        '[WindowsFeature]SYSTEM_ADS_Feature_RSAT-AD-Tools'
      }
      Log SYSTEM_AllNodes_Completed {
        #The message below gets written to the Microsoft-Windows-Desired State Configuration/Analytic log
        Message   = '[SYSTEM]All Nodes Configuration Completed'
        DependsOn = $allNodesCompletedDependsOn
      }
    }

    #For all servers with SharePoint Role
    Node $AllNodes.Where{ $_.IsSPSServer }.NodeName {
      Group AddSPSetupAccountToAdminGroup {
        GroupName            = "Administrators"
        Ensure               = "Present"
        MembersToInclude     = $Node.LocalAdmins
        Credential           = $ADSETUP
        PsDscRunAsCredential = $ADSETUP
      }
      #Configure CredSSP Server | Client
      xCredSSP SECURITY_CredSSPServer {
        Ensure = 'Present'
        Role   = 'Server'
      }
      xCredSSP SECURITY_CredSSPClient {
        Ensure            = 'Present'
        Role              = 'Client'
        DelegateComputers = "*.$($ConfigurationData.NonNodeData.DomainName)"
      }
      #With CLIConfg utility, create the SQL Server alias
      $aliasSQLs = $ConfigurationData.NonNodeData.SQLAlias
      foreach ($aliasSQL in $aliasSQLs) {
        SqlAlias "MIDDLEWARE_SqlAlias_$($aliasSQL.Name)" {
          Ensure            = 'Present'
          Protocol          = 'TCP'
          TcpPort           = $aliasSQL.Port
          UseDynamicTcpPort = $False
          Name              = $aliasSQL.ServerAlias
          ServerName        = "$($aliasSQL.ServerName)\$($aliasSQL.InstanceName)"
        }
      }

      # Trust the SQL Server TLS certificate. When the SQL tier forces connection
      # encryption (NonNodeData.SQL.ForceEncryption), SharePoint refuses to connect
      # unless it trusts the SQL certificate's chain. Import the SQL certificate's
      # public .cer into LocalMachine\Root so every SharePoint node trusts it. Gated on
      # the same flag as the SQL side so the two stay in lock-step (both opt-in together).
      if ($ConfigurationData.NonNodeData.SQL -and $ConfigurationData.NonNodeData.SQL.ForceEncryption) {
        $spSqlCertName = if ($ConfigurationData.NonNodeData.SQL.CertificateName) { $ConfigurationData.NonNodeData.SQL.CertificateName } else { 'SQLServerCert' }
        $spSqlCertInfo = $ConfigurationData.NonNodeData.ADC.certificates | Where-Object -FilterScript { $_.Name -eq $spSqlCertName }
        if ($null -eq $spSqlCertInfo) {
          throw ("NonNodeData.SQL.ForceEncryption is enabled but no ADC certificate named '{0}' was found in NonNodeData.ADC.certificates (needed so SharePoint trusts the SQL TLS certificate)." -f $spSqlCertName)
        }
        $spSqlCertThumbprint = Get-CertThumbprint -CertPath "$($spSqlCertInfo.CertPath)"
        #Import the SQL Server certificate into LocalMachine\Root (public key only, no password)
        CertificateImport MIDDLEWARE_TrustSqlServerCert {
          Thumbprint = $spSqlCertThumbprint.Thumbprint
          Path       = "$($spSqlCertInfo.CertPath)"
          Location   = 'LocalMachine'
          Store      = 'Root'
          Ensure     = 'Present'
        }
      }

      #Initialize variables for SharePoint Source Path.
      # Resolution is delegated to Resolve-ProductPaths so customers can override
      # NonNodeData.SharePoint.SourcePath / .DestinationPath / .Subfolders.* in their .psd1
      # without touching the configuration script. Defaults preserve the original layout:
      #   <SourcePath>\SPS  /  <Drives.Data>\SoftwarePackages\SPS  with BIN / LP / CU subfolders.
      $spPaths = Resolve-ProductPaths `
        -ProductConfig    $ConfigurationData.NonNodeData.SharePoint `
        -SourceRoot       $ConfigurationData.NonNodeData.SourcePath `
        -DestinationRoot  (Join-NodePath $ConfigurationData.NonNodeData.Drives.Data 'SoftwarePackages') `
        -DefaultSubFolder 'SPS'
      #Copy the SharePoint installation files from the Azure File Share
      File APPLICATION_SpsGetSources {
        Ensure          = 'Present'
        Type            = 'Directory'
        SourcePath      = $spPaths.Source
        DestinationPath = $spPaths.Destination
        Recurse         = $true
        MatchSource     = $true
        Force           = $true
        Checksum        = 'modifiedDate'
        Credential      = $SETUP
      }
      #Install the SharePoint prerequisites
      if ($Node.SPVersion -eq 'SE') {
        $requiredFeatures = @(
          'NET-WCF-Pipe-Activation45', 'NET-WCF-HTTP-Activation45', 'NET-WCF-TCP-Activation45',
          'Web-Server', 'Web-WebServer', 'Web-Common-Http', 'Web-Static-Content', 'Web-Default-Doc',
          'Web-Dir-Browsing', 'Web-Http-Errors', 'Web-App-Dev', 'Web-Asp-Net45', 'Web-Net-Ext45',
          'Web-ISAPI-Ext', 'Web-ISAPI-Filter', 'Web-Health', 'Web-Http-Logging', 'Web-Log-Libraries',
          'Web-Request-Monitor', 'Web-Http-Tracing', 'Web-Security', 'Web-Basic-Auth',
          'Web-Windows-Auth', 'Web-Filtering', 'Web-Performance', 'Web-Stat-Compression',
          'Web-Dyn-Compression', 'WAS', 'WAS-Process-Model', 'WAS-Config-APIs'
        )

        foreach ($feature in $requiredFeatures) {
          WindowsFeature "WindowsFeature-$feature" {
            Ensure = 'Present'
            Name   = $feature
          }
        }
      }
      SPInstallPrereqs APPLICATION_SpsInstallPrereqs {
        DependsOn        = '[File]APPLICATION_SpsGetSources'
        Ensure           = 'Present'
        IsSingleInstance = 'Yes'
        InstallerPath    = (Join-NodePath $spPaths.Binaries 'prerequisiteinstaller.exe')
        OnlineMode       = $True
      }

      #IIS clean up
      $appPoolToRemove = @('.NET v2.0', '.NET v2.0 Classic', '.NET v4.5', '.NET v4.5 Classic', 'Classic .NET AppPool', 'DefaultAppPool')
      foreach ($appPool in $appPoolToRemove) {
        WebAppPool ('MIDDLEWARE_' + $appPool.Replace(' ', '')) {
          DependsOn = '[SPInstallPrereqs]APPLICATION_SpsInstallPrereqs'
          Ensure    = 'Absent'
          Name      = $appPool
        }
      }
      WebSite MIDDLEWARE_RemoveDefaultWebSite {
        DependsOn    = '[SPInstallPrereqs]APPLICATION_SpsInstallPrereqs'
        Ensure       = 'Absent'
        Name         = 'Default Web Site'
        PhysicalPath = 'C:\inetpub\wwwroot'
      }
      #Configure IIS logging
      File MIDDLEWARE_IIS-LogFolder {
        DependsOn       = '[SPInstallPrereqs]APPLICATION_SpsInstallPrereqs'
        Ensure          = 'Present'
        Type            = 'Directory'
        DestinationPath = "$($ConfigurationData.NonNodeData.Drives.Logs)\$($ConfigurationData.NonNodeData.IIS.LogFolder)"
      }
      IisLogging MIDDLEWARE_IIS-ConfigureLogFolder {
        DependsOn = '[File]MIDDLEWARE_IIS-LogFolder'
        LogPath   = "$($ConfigurationData.NonNodeData.Drives.Logs)\$($ConfigurationData.NonNodeData.IIS.LogFolder)"
      }
      #Configure IIS HTTPERR
      File MIDDLEWARE_IIS-LogFolderHTTPERR {
        DependsOn       = '[SPInstallPrereqs]APPLICATION_SpsInstallPrereqs'
        Ensure          = 'Present'
        Type            = 'Directory'
        DestinationPath = "$($ConfigurationData.NonNodeData.Drives.Logs)\$($ConfigurationData.NonNodeData.IIS.httpErrFolder)"
      }
      Registry MIDDLEWARE_IIS-RegLogFolderHTTPERR {
        DependsOn = '[File]MIDDLEWARE_IIS-LogFolderHTTPERR'
        Key       = 'HKEY_LOCAL_MACHINE\System\CurrentControlSet\Services\HTTP\Parameters'
        ValueName = 'ErrorLoggingDir'
        ValueType = 'String'
        ValueData = "$($ConfigurationData.NonNodeData.Drives.Logs)\$($ConfigurationData.NonNodeData.IIS.httpErrFolder)"
        Ensure    = 'Present'
      }
      # Kerberos web applications (#138): every web application shares the IISAPP application pool
      # account, which owns the HTTP/<host> SPNs. With IIS kernel-mode authentication (the default) the
      # Kerberos ticket is decrypted with the computer account of the server, which cannot work in a
      # multi-server farm because the SPN is on a domain account. useAppPoolCredentials makes IIS
      # decrypt it with the application pool identity instead (it needs kernel mode to stay enabled).
      if ($hasKerberosWebApp) {
        WebConfigProperty MIDDLEWARE_IIS-WindowsAuthUseAppPoolCredentials {
          DependsOn    = '[SPInstallPrereqs]APPLICATION_SpsInstallPrereqs'
          WebsitePath  = 'MACHINE/WEBROOT/APPHOST'
          Filter       = 'system.webServer/security/authentication/windowsAuthentication'
          PropertyName = 'useAppPoolCredentials'
          Value        = 'True'
          Ensure       = 'Present'
        }
      }
      #Install SharePoint Binaries
      SPInstall APPLICATION_SpsInstallSharePoint {
        DependsOn        = '[SPInstallPrereqs]APPLICATION_SpsInstallPrereqs'
        Ensure           = 'Present'
        IsSingleInstance = 'Yes'
        BinaryDir        = $spPaths.Binaries
        ProductKey       = "$($ConfigurationData.NonNodeData.SharePoint.ProductKey)"
        DataPath         = "$($ConfigurationData.NonNodeData.Drives.Data)\OfficeServer\Data"
      }
      Log APPLICATION_SpsInstallSharePoint_Completed {
        #The message below gets written to the Microsoft-Windows-Desired State Configuration/Analytic log
        Message   = '[SPInstall]Installation of SharePoint Server Completed'
        DependsOn = '[SPInstall]APPLICATION_SpsInstallSharePoint'
      }
      # Installation of SharePoint Language Packs (data-driven).
      # When NonNodeData.SharePoint.LanguagePacks is null or empty, no SPInstallLanguagePack
      # resources are emitted and the SPProductUpdate (CU) resource chains directly off SPInstall.
      # When one or more locales are listed, each pack installs sequentially (chained via DependsOn)
      # to avoid concurrent SharePoint setup invocations, and the CU resource depends on the last pack.
      $spLanguagePacks = $ConfigurationData.NonNodeData.SharePoint.LanguagePacks
      $cuDependsOn = '[SPInstall]APPLICATION_SpsInstallSharePoint'
      if ($null -ne $spLanguagePacks -and $spLanguagePacks.Count -gt 0) {
        $previousLangPackResource = '[SPInstall]APPLICATION_SpsInstallSharePoint'
        foreach ($spLanguagePack in $spLanguagePacks) {
          # Sanitise the locale code (e.g. 'fr-fr' -> 'frfr') to build a valid DSC resource identifier.
          $lpToken = ($spLanguagePack -replace '[^A-Za-z0-9]', '')
          $lpResourceName = "APPLICATION_SpsLangPack_$lpToken"
          SPInstallLanguagePack $lpResourceName {
            DependsOn = $previousLangPackResource
            Ensure    = 'Present'
            BinaryDir = (Join-NodePath $spPaths.LanguagePack $spLanguagePack)
          }
          # Log the progress of the installation of each Language Pack
          Log "APPLICATION_SpsInstallLanguagePack_${lpToken}_Completed" {
            #The message below gets written to the Microsoft-Windows-Desired State Configuration/Analytic log
            Message   = "[SPInstallLanguagePack]Installation of Language Pack $spLanguagePack Completed"
            DependsOn = "[SPInstallLanguagePack]$lpResourceName"
          }
          $previousLangPackResource = "[SPInstallLanguagePack]$lpResourceName"
        }
        # CU must wait for the final language pack so binary patching applies to every installed locale.
        $cuDependsOn = $previousLangPackResource
      }
      # Add SharePoint diagnostic logs folder
      File APPLICATION_SpsApplyDiagLogFolder {
        Ensure          = 'Present'
        Type            = 'Directory'
        DestinationPath = "$($ConfigurationData.NonNodeData.Drives.Logs)\$($ConfigurationData.NonNodeData.SharePoint.DiagnosticLogs)"
      }
      # Add SharePoint Usage logs folder
      File APPLICATION_SpsApplyUsageLogFolder {
        Ensure          = 'Present'
        Type            = 'Directory'
        DestinationPath = "$($ConfigurationData.NonNodeData.Drives.Logs)\$($ConfigurationData.NonNodeData.SharePoint.UsageLogs)"
      }
      #Install SharePoint Server Cumulative Updates.
      # UberCumulativeUpdate may be either a fully-qualified path (used as-is, the original
      # behaviour) or a path relative to $spPaths.CumulativeUpdate. Detecting via IsPathRooted
      # preserves backward compatibility for existing .psd1 files.
      $spCuValue = $ConfigurationData.NonNodeData.SharePoint.UberCumulativeUpdate
      $spCuSetupFile = if ([System.IO.Path]::IsPathRooted($spCuValue)) {
        $spCuValue
      }
      else {
        Join-NodePath $spPaths.CumulativeUpdate $spCuValue
      }
      SPProductUpdate 'APPLICATION_SpsCumulativeUpdateUberInstallation' {
        DependsOn            = $cuDependsOn
        SetupFile            = $spCuSetupFile
        ShutdownServices     = $false
        Ensure               = 'Present'
        PsDscRunAsCredential = $SETUP
      }
      # Log the progress of the installation of SharePoint Server
      Log APPLICATION_SpsCumulativeUpdateUberInstallation_Completed {
        #The message below gets written to the Microsoft-Windows-Desired State Configuration/Analytic log
        Message   = '[SPProductUpdate]Installation of Cumulative Update Completed'
        DependsOn = '[SPProductUpdate]APPLICATION_SpsCumulativeUpdateUberInstallation'
      }

      if ($hasWorkflow) {
        $wfClientSource = Join-NodePath (Join-NodePath $ConfigurationData.NonNodeData.SourcePath 'SWM\BIN') $swmWorkflow.ClientFileName
        $wfClientDestination = Join-NodePath (Join-NodePath $ConfigurationData.NonNodeData.Drives.Data 'SoftwarePackages\SWM\BIN') $swmWorkflow.ClientFileName
        File APPLICATION_SpsWorkflowClientGetSources {
          SourcePath      = $wfClientSource
          DestinationPath = $wfClientDestination
          Type            = 'File'
          Ensure          = 'Present'
          Credential      = $SETUP
          MatchSource     = $true
        }
        # Microsoft requires the previous client to be uninstalled before the new one is installed (the ProductId
        # changes with every version, so MsiPackage cannot upgrade in place).
        $wfClientDependsOn = @('[File]APPLICATION_SpsWorkflowClientGetSources')
        $wfPreviousIndex = 0
        foreach ($wfPreviousProductId in $wfPreviousClientProductIds) {
          $wfPreviousIndex++
          MsiPackage "APPLICATION_SpsWorkflowClientRemove$wfPreviousIndex" {
            DependsOn = '[File]APPLICATION_SpsWorkflowClientGetSources'
            Ensure    = 'Absent'
            Path      = $wfClientDestination
            ProductId = $wfPreviousProductId
          }
          $wfClientDependsOn += "[MsiPackage]APPLICATION_SpsWorkflowClientRemove$wfPreviousIndex"
        }
        MsiPackage APPLICATION_SpsWorkflowClientInstall {
          DependsOn = $wfClientDependsOn
          Ensure    = 'Present'
          Path      = $wfClientDestination
          ProductId = $swmWorkflow.ClientProductId
        }
        Log APPLICATION_SpsWorkflowClient_Completed {
          Message   = '[MsiPackage]SharePoint Workflow Manager Client installed'
          DependsOn = '[MsiPackage]APPLICATION_SpsWorkflowClientInstall'
        }
      }
    }
    #For All SharePoint servers MASTER
    Node $SPSMaster {
      #New SPFarm Object
      $sqlAliasADM = $ConfigurationData.NonNodeData.SQLAlias | Where-Object -FilterScript { $_.Name -eq 'ADMIN' }
      $sqlAliasSVC = $ConfigurationData.NonNodeData.SQLAlias | Where-Object -FilterScript { $_.Name -eq 'SERVICES' }
      # Serve Central Admin over HTTPS when CentralAdministrationUrl is an https URL: SPFarm
      # provisions the binding, the SPCertificate loop imports SharePointAdminCert, then a
      # Script binds it. Empty URL keeps plain HTTP. See wiki/Configuration.md for the flow.
      $spCentralAdminUrl = $ConfigurationData.NonNodeData.SharePoint.CentralAdministrationUrl
      $useHttpsCentralAdmin = (-not [string]::IsNullOrWhiteSpace($spCentralAdminUrl)) -and ($spCentralAdminUrl -like 'https://*')
      if ($useHttpsCentralAdmin) {
        $spAdminCert = $ConfigurationData.NonNodeData.ADC.certificates | Where-Object -FilterScript { $_.Name -eq 'SharePointAdminCert' }
        if ($null -eq $spAdminCert) {
          throw "NonNodeData.SharePoint.CentralAdministrationUrl is set to an HTTPS URL but no ADC certificate named 'SharePointAdminCert' was found in NonNodeData.ADC.certificates (needed to bind the Central Administration SSL certificate)."
        }
        try {
          $getSPAdminCertificate = Get-CertThumbprint -CertPath "$($spAdminCert.CertPath)"
        }
        catch {
          Write-Error "Failed to retrieve the Central Administration certificate: $_"
          throw
        }
        # Baked into the binding Script below (thumbprint = cert lookup, host = SNI host).
        $spCentralAdminCertThumbprint = $getSPAdminCertificate.Thumbprint
        $spCentralAdminHost = ([System.Uri]$spCentralAdminUrl).Host
      }
      # DatabaseServerCertificateHostName is validated by MSFT_SPFarm with
      # [ValidateNotNullOrEmpty()], so it must be OMITTED entirely when no host name is
      # configured (the default 'Optional' level) — passing an empty string fails at apply.
      # DSC resource keywords cannot be splatted, so the SPFarm block is emitted with or
      # without the property depending on whether a host name was supplied.
      if ([string]::IsNullOrWhiteSpace($sqlDbCertHostName)) {
        SPFarm APPLICATION_SpsCreateSPFarm {
          DependsOn                    = '[SqlAlias]MIDDLEWARE_SqlAlias_ADMIN', '[SPProductUpdate]APPLICATION_SpsCumulativeUpdateUberInstallation'
          PsDscRunAsCredential         = $SETUP
          Ensure                       = 'Present'
          IsSingleInstance             = 'Yes'
          DatabaseServer               = $sqlAliasADM.ServerAlias
          FarmConfigDatabaseName       = "$($ConfigurationData.NonNodeData.SharePoint.FarmConfigDatabaseName)"
          Passphrase                   = $PassPhrase
          FarmAccount                  = $FARM
          AdminContentDatabaseName     = "$($ConfigurationData.NonNodeData.SharePoint.AdminContentDatabaseName)"
          CentralAdministrationPort    = "$($ConfigurationData.NonNodeData.SharePoint.CentralAdministrationPort)"
          CentralAdministrationUrl     = "$spCentralAdminUrl"
          RunCentralAdmin              = $true
          ServerRole                   = $Node.SPServerRole
          DatabaseConnectionEncryption = $sqlDbConnectionEncryption
        }
      }
      else {
        SPFarm APPLICATION_SpsCreateSPFarm {
          DependsOn                         = '[SqlAlias]MIDDLEWARE_SqlAlias_ADMIN', '[SPProductUpdate]APPLICATION_SpsCumulativeUpdateUberInstallation'
          PsDscRunAsCredential              = $SETUP
          Ensure                            = 'Present'
          IsSingleInstance                  = 'Yes'
          DatabaseServer                    = $sqlAliasADM.ServerAlias
          FarmConfigDatabaseName            = "$($ConfigurationData.NonNodeData.SharePoint.FarmConfigDatabaseName)"
          Passphrase                        = $PassPhrase
          FarmAccount                       = $FARM
          AdminContentDatabaseName          = "$($ConfigurationData.NonNodeData.SharePoint.AdminContentDatabaseName)"
          CentralAdministrationPort         = "$($ConfigurationData.NonNodeData.SharePoint.CentralAdministrationPort)"
          CentralAdministrationUrl          = "$spCentralAdminUrl"
          RunCentralAdmin                   = $true
          ServerRole                        = $Node.SPServerRole
          DatabaseConnectionEncryption      = $sqlDbConnectionEncryption
          DatabaseServerCertificateHostName = $sqlDbCertHostName
        }
      }
      # Early marker for the non-master join; SPSMaster_Completed is too late (it waits for the join, see #74).
      Log APPLICATION_SPSFarmCreated_Completed {
        Message   = '[SPFarm]SharePoint Farm Created'
        DependsOn = '[SPFarm]APPLICATION_SpsCreateSPFarm'
      }
      # Add SharePoint Managed Account.
      # Allowlist of Secrets.psd1 entries that SharePoint owns as Managed Accounts.
      # The list is read from NonNodeData.SharePoint.ManagedAccounts so customers can extend
      # it (e.g. add a dedicated Workflow / custom service-app account) without forking the
      # configuration script. When the key is omitted the historical default
      # @('FARM', 'IISAPP', 'SEARCH') is used. The allowlist approach guarantees that
      # unrelated entries added to Secrets.psd1 (PULLSETUP / IISPULLAPP for the DSC pull
      # server, SQL / OOS / monitoring accounts, etc.) never leak into the SPS MOF.
      $spManagedAccountNames = if ($ConfigurationData.NonNodeData.SharePoint.ManagedAccounts) {
        $ConfigurationData.NonNodeData.SharePoint.ManagedAccounts
      }
      else {
        @('FARM', 'IISAPP', 'SEARCH')
      }
      $spManagedAccounts = $secretsData.serviceAccounts | Where-Object -FilterScript {
        $spManagedAccountNames -contains $_.Name
      }
      foreach ($spManagedAccount in $spManagedAccounts) {
        $name = $spManagedAccount.Name
        $username = "$($spManagedAccount.UserName)"
        $password = ConvertTo-SecureString $spManagedAccount.Password -AsPlainText -Force
        $credential = New-Object -TypeName System.Management.Automation.PSCredential `
          -ArgumentList $username, $password

        SPManagedAccount ('APPLICATION_SpsManagedAccount_' + $name) {
          DependsOn            = '[SPFarm]APPLICATION_SpsCreateSPFarm'
          Ensure               = 'Present'
          AccountName          = $username
          Account              = $credential
          PsDscRunAsCredential = $SETUP
        }
      }
      # Add Certificates for SPWebApplication
      # Skip non-SharePoint certs: DSC pull-server, Office Online Server, and SQL Server certs are
      # imported elsewhere (DscPull/OfficeOnline by their own Node blocks; SQL by CfgAppSql).
      $spCertificates = $ConfigurationData.NonNodeData.ADC.certificates | Where-Object -FilterScript { $_.Name -ne 'OfficeOnlineCert' -and `
          $_.Name -ne 'SQLServerCert' -and `
          $_.Name -ne 'DscPullCert' }
      foreach ($spCertificate in $spCertificates) {
        #Import certificate in Sharepoint
        SPCertificate "APPLICATION_SpsPFXCert_$($spCertificate.Name)" {
          CertificateFilePath  = "$($spCertificate.PfxPath)"
          PsDscRunAsCredential = $ADSETUP
          Ensure               = 'Present'
          # Per-cert PFX password: resolves the PSCredential auto-materialised by the secrets loader
          # in Secrets.psd1 (Name = $spCertificate.Name, e.g. 'SharePointCert'). Fails fast at
          # compile time if the Secrets entry is missing.
          CertificatePassword  = (Get-Variable -Name $spCertificate.Name -ValueOnly)
          Exportable           = $true
          DependsOn            = '[SPFarm]APPLICATION_SpsCreateSPFarm'
        }
      }

      # Bind the imported SharePointAdminCert to the Central Admin Default-zone SSL binding.
      # SPFarm provisions the binding but never assigns a certificate on SPSE — a known gap
      # tracked upstream at dsccommunity/SharePointDsc#1436 (no native resource yet). Script
      # bodies are strings so the compile-time thumbprint/host/port are baked in (runtime vars
      # escaped). The SetScript retries: right after SPCertificate import the cert/binding can
      # briefly not be bindable yet, so it loops until the binding actually carries the cert.
      # Remove this once SPFarm/an SPCentralAdministration resource handles the cert.
      if ($useHttpsCentralAdmin) {
        Script APPLICATION_SpsBindCentralAdminCertificate {
          DependsOn            = '[SPCertificate]APPLICATION_SpsPFXCert_SharePointAdminCert'
          PsDscRunAsCredential = $SETUP
          GetScript            = "@{ Result = '' }"
          TestScript           = "`$ca = Get-SPWebApplication -IncludeCentralAdministration | Where-Object { `$_.IsAdministrationWebApplication -eq `$true }; if (`$null -eq `$ca) { return `$false }; `$b = `$ca.IisSettings[[Microsoft.SharePoint.Administration.SPUrlZone]::Default].SecureBindings; if (`$null -eq `$b -or `$b.Count -eq 0) { return `$false }; return (`$null -ne (`$b | Where-Object { `$_.Certificate -and `$_.Certificate.Thumbprint -eq '$($spCentralAdminCertThumbprint)' }))"
          SetScript            = "`$thumb = '$($spCentralAdminCertThumbprint)'; `$deadline = (Get-Date).AddMinutes(5); `$bound = `$false; while (-not `$bound -and (Get-Date) -lt `$deadline) { try { `$cert = Get-SPCertificate -Thumbprint `$thumb -Store 'EndEntity' -ErrorAction SilentlyContinue; if (`$null -ne `$cert) { `$ca = Get-SPWebApplication -IncludeCentralAdministration | Where-Object { `$_.IsAdministrationWebApplication -eq `$true }; Set-SPWebApplication -Identity `$ca -Zone Default -Port $($ConfigurationData.NonNodeData.SharePoint.CentralAdministrationPort) -HostHeader '$($spCentralAdminHost)' -SecureSocketsLayer -Certificate `$cert -UseServerNameIndication; `$ca = Get-SPWebApplication -IncludeCentralAdministration | Where-Object { `$_.IsAdministrationWebApplication -eq `$true }; `$b = `$ca.IisSettings[[Microsoft.SharePoint.Administration.SPUrlZone]::Default].SecureBindings; if (`$null -ne (`$b | Where-Object { `$_.Certificate -and `$_.Certificate.Thumbprint -eq `$thumb })) { `$bound = `$true } } } catch { }; if (-not `$bound) { Start-Sleep -Seconds 15 } }; if (-not `$bound) { throw ('Failed to bind certificate ' + `$thumb + ' to Central Administration after retrying for 5 minutes. Verify SharePointAdminCert import and the CA HTTPS binding.') }"
        }
      }

      #Configuration of SharePoint Diagnostic Logging
      SPDiagnosticLoggingSettings APPLICATION_SpsApplyDiagLogSettings {
        DependsOn                                   = '[SPFarm]APPLICATION_SpsCreateSPFarm', '[File]APPLICATION_SpsApplyDiagLogFolder'
        PsDscRunAsCredential                        = $SETUP
        IsSingleInstance                            = 'Yes'
        LogPath                                     = "$($configurationData.NonNodeData.Drives.Logs)\$($ConfigurationData.NonNodeData.SharePoint.DiagnosticLogs)"
        LogSpaceInGB                                = 20
        AppAnalyticsAutomaticUploadEnabled          = $false
        CustomerExperienceImprovementProgramEnabled = $false
        DaysToKeepLogs                              = 30
        DownloadErrorReportingUpdatesEnabled        = $false
        ErrorReportingAutomaticUploadEnabled        = $false
        ErrorReportingEnabled                       = $false
        EventLogFloodProtectionEnabled              = $false
        LogCutInterval                              = 30
        LogMaxDiskSpaceUsageEnabled                 = $true
        ScriptErrorReportingDelay                   = 30
        ScriptErrorReportingEnabled                 = $true
        ScriptErrorReportingRequireAuth             = $true
      }
      # Add SharePoint Service Application Pool
      SPServiceAppPool APPLICATION_SpsSvcAppMainServiceAppPool {
        DependsOn            = '[SPFarm]APPLICATION_SpsCreateSPFarm'
        PsDscRunAsCredential = $SETUP
        Name                 = $ConfigurationData.NonNodeData.SharePoint.ServiceAppPoolName
        Ensure               = 'Present'
        ServiceAccount       = $IISAPP.UserName
      }
      # Add SharePoint State Service Application
      SPStateServiceApp APPLICATION_SpsSvcAppStateServiceApp {
        DependsOn            = '[SPFarm]APPLICATION_SpsCreateSPFarm'
        PsDscRunAsCredential = $SETUP
        Name                 = $ConfigurationData.NonNodeData.SharePoint.Services.StateService.Name
        Ensure               = 'Present'
        DatabaseServer       = $sqlAliasSVC.ServerAlias
        DatabaseName         = $ConfigurationData.NonNodeData.SharePoint.Services.StateService.DatabaseName
      }
      # Add SharePoint Session State Service Application
      SPSessionStateService APPLICATION_SpsSvcAppSessionStateServiceApp {
        DependsOn            = '[SPFarm]APPLICATION_SpsCreateSPFarm'
        PsDscRunAsCredential = $SETUP
        DatabaseName         = $ConfigurationData.NonNodeData.SharePoint.Services.SessionState.DatabaseName
        DatabaseServer       = $sqlAliasSVC.ServerAlias
        Ensure               = 'Present'
      }
      # Add SharePoint Usage Service Application
      SPUsageApplication APPLICATION_SpsSvcAppUsageServiceApp {
        DependsOn            = '[SPFarm]APPLICATION_SpsCreateSPFarm'
        PsDscRunAsCredential = $SETUP
        Name                 = $ConfigurationData.NonNodeData.SharePoint.Services.UsageService.Name
        DatabaseServer       = $sqlAliasSVC.ServerAlias
        DatabaseName         = $ConfigurationData.NonNodeData.SharePoint.Services.UsageService.DatabaseName
        UsageLogCutTime      = 5
        UsageLogMaxSpaceGB   = 5
        UsageLogLocation     = "$($configurationData.NonNodeData.Drives.Logs)\$($ConfigurationData.NonNodeData.SharePoint.UsageLogs)"
      }
      #Distributed Cache Service Configuration
      if ($null -eq $Node.CacheSize) {
        $dcCacheSizeInMB = 1024
      }
      else {
        $dcCacheSizeInMB = $Node.CacheSize
      }
      if ($Node.IsAFCache) {
        # Cache node: provision the instance. ServerProvisionOrder serialises across cache nodes.
        SPDistributedCacheService APPLICATION_SpsEnableDistributedCache {
          DependsOn            = '[SPFarm]APPLICATION_SpsCreateSPFarm'
          PsDscRunAsCredential = $SETUP
          Name                 = 'AppFabricCachingService'
          Ensure               = 'Present'
          CacheSizeInMB        = $dcCacheSizeInMB
          ServiceAccount       = $IISAPP.UserName
          CreateFirewallRules  = $true
          ServerProvisionOrder = $dcServers
        }
      }
      else {
        # Non-cache node: ensure no Distributed Cache instance is running here.
        SPDistributedCacheService APPLICATION_SpsEnableDistributedCache {
          DependsOn            = '[SPFarm]APPLICATION_SpsCreateSPFarm'
          PsDscRunAsCredential = $SETUP
          Name                 = 'AppFabricCachingService'
          Ensure               = 'Absent'
          CacheSizeInMB        = $dcCacheSizeInMB
          ServiceAccount       = $IISAPP.UserName
          CreateFirewallRules  = $true
        }
      }
      #Outgoing Email Settings for Central Administration Web Application
      # Target the HTTPS Central Admin vanity URL when configured, otherwise the default
      # http://<node>:<port> address.
      $spCentralAdminWebAppUrl = if ($useHttpsCentralAdmin) {
        $spCentralAdminUrl
      }
      else {
        "http://$($Node.NodeName):$($ConfigurationData.NonNodeData.SharePoint.CentralAdministrationPort)"
      }
      SPOutgoingEmailSettings APPLICATION_OutgoingEmailCA {
        DependsOn            = '[SPFarm]APPLICATION_SpsCreateSPFarm'
        PsDscRunAsCredential = $SETUP
        WebAppUrl            = $spCentralAdminWebAppUrl
        CharacterSet         = $ConfigurationData.NonNodeData.SharePoint.MailSettings.CharacterSet
        SMTPServer           = $ConfigurationData.NonNodeData.SharePoint.MailSettings.SMTPServer
        ReplyToAddress       = $ConfigurationData.NonNodeData.SharePoint.MailSettings.ReplyToAddress
        FromAddress          = $ConfigurationData.NonNodeData.SharePoint.MailSettings.FromAddress
      }
      <#Configure CEIP Data Collection SPTimerJob
  Name                    TypeName
  ----                    --------
  job-static-ceip         Microsoft.Office.Server.Diagnostics.StaticSqmDataCollectionJob
  job-ceip-datacollection Microsoft.SharePoint.Administration.SPSqmTimerJobDefinition#>
      SPTimerJobState APPLICATION_CEIPStaticJobDefinition {
        DependsOn            = '[SPFarm]APPLICATION_SpsCreateSPFarm'
        PsDscRunAsCredential = $SETUP
        TypeName             = 'Microsoft.Office.Server.Diagnostics.StaticSqmDataCollectionJob'
        Schedule             = 'daily between 00:00:00 and 00:00:00'
        WebAppUrl            = 'N/A'
        Enabled              = $false
      }
      SPTimerJobState APPLICATION_CEIPDataCollectionJobDefinition {
        DependsOn            = '[SPFarm]APPLICATION_SpsCreateSPFarm'
        PsDscRunAsCredential = $SETUP
        TypeName             = 'Microsoft.SharePoint.Administration.SPSqmTimerJobDefinition'
        Schedule             = 'daily between 04:30:00 and 04:30:00'
        WebAppUrl            = 'N/A'
        Enabled              = $false
      }
      #Health Analyzer Rule Configuration
      SPHealthAnalyzerRuleState APPLICATION_SPHealthRuleDisableAppPoolAccountAdmin {
        DependsOn            = '[SPFarm]APPLICATION_SpsCreateSPFarm'
        PsDscRunAsCredential = $SETUP
        Name                 = 'Accounts used by application pools or service identities are in the local machine Administrators group.'
        Enabled              = $False
      }
      SPHealthAnalyzerRuleState APPLICATION_SPHealthRuleDisableBuiltInAccounts {
        DependsOn            = '[SPFarm]APPLICATION_SpsCreateSPFarm'
        PsDscRunAsCredential = $SETUP
        Name                 = 'Built-in accounts are used as application pool or service identities.'
        Enabled              = $False
      }
      #Initialize variables for all Service Applications and all Web Applications
      $sqlAliasSVC = $ConfigurationData.NonNodeData.SQLAlias | Where-Object -FilterScript { $_.Name -eq 'SERVICES' }
      $sqlAliasWEB = $ConfigurationData.NonNodeData.SQLAlias | Where-Object -FilterScript { $_.Name -eq 'CONTENT' }
      $uspSvcAppName = $ConfigurationData.NonNodeData.SharePoint.Services.UserProfile.Name
      $mmsSvcAppName = $ConfigurationData.NonNodeData.SharePoint.Services.ManagedMetadataService.Name
      $mySiteHostLocation = $ConfigurationData.NonNodeData.SharePoint.Services.UserProfile.MySiteHostLocation
      $superUserServiceAccount = $serviceAccounts | Where-Object -FilterScript { $_.Name -eq 'SUPERUSER' }
      $superReaderServiceAccount = $serviceAccounts | Where-Object -FilterScript { $_.Name -eq 'SUPEREADER' }

      # Add SharePoint Managed Metadata Service Application
      SPManagedMetaDataServiceApp APPLICATION_SpsSvcAppManagedMetadataServiceApp {
        DependsOn                     = '[SPServiceAppPool]APPLICATION_SpsSvcAppMainServiceAppPool', `
          '[SqlAlias]MIDDLEWARE_SqlAlias_SERVICES'
        PsDscRunAsCredential          = $SETUP
        Name                          = $mmsSvcAppName
        ProxyName                     = $mmsSvcAppName
        ApplicationPool               = $ConfigurationData.NonNodeData.SharePoint.ServiceAppPoolName
        DatabaseServer                = $sqlAliasSVC.ServerAlias
        DatabaseName                  = $ConfigurationData.NonNodeData.SharePoint.Services.ManagedMetadataService.DatabaseName
        Ensure                        = 'Present'
        DefaultLanguage               = 1036
        Languages                     = @(1033, 1036)
        ContentTypePushdownEnabled    = $true
        ContentTypeSyndicationEnabled = $true
      }
      SPManagedMetaDataServiceAppDefault APPLICATION_SpsSvcAppManagedMetadataServiceAppDefault {
        DependsOn                      = '[SPManagedMetaDataServiceApp]APPLICATION_SpsSvcAppManagedMetadataServiceApp'
        PsDscRunAsCredential           = $SETUP
        ServiceAppProxyGroup           = 'default'
        DefaultSiteCollectionProxyName = $mmsSvcAppName
        DefaultKeywordProxyName        = $mmsSvcAppName
      }

      # Add each web application from configuration data file
      $spWebApps = $ConfigurationData.NonNodeData.SharePoint.WebApplications
      foreach ($spWebApp in $spWebApps) {
        # Get certificate information via the WebApp.CertName indirection so the descriptive WebApp
        # name (e.g. 'SharePoint') can differ from the cert/Secrets entry name (e.g. 'SharePointCert').
        $getCertInfo = $ConfigurationData.NonNodeData.ADC.certificates | Where-Object -FilterScript { $_.Name -eq "$($spWebApp.CertName)" }
        #Retrieve the certificate Thumprint from CertPath
        try {
          $getSPCertificate = Get-CertThumbprint -CertPath "$($getCertInfo.CertPath)"
        }
        catch {
          Write-Error "Failed to retrieve the certificate: $_"
          throw
        }

        if ($null -eq $spWebApp.HostHeader) {
          SPWebApplication "APPLICATION_SpsWebApplication_$($spWebApp.Name)" {
            DependsOn               = '[SPManagedMetaDataServiceApp]APPLICATION_SpsSvcAppManagedMetadataServiceApp'
            PsDscRunAsCredential    = $SETUP
            Name                    = "$($spWebApp.Name)"
            ApplicationPool         = "$($spWebApp.ApplicationPool)"
            ApplicationPoolAccount  = $IISAPP.UserName
            AllowAnonymous          = $false
            DatabaseName            = "$($spWebApp.ContentDBName)"
            DatabaseServer          = $sqlAliasWEB.ServerAlias
            WebAppUrl               = "$($spWebApp.Url)"
            Ensure                  = 'Present'
            Path                    = "$($spWebApp.Path)"
            Port                    = $spWebApp.Port
            CertificateThumbprint   = "$($getSPCertificate.Thumbprint)"
            UseServerNameIndication = $false
          }
        }
        else {
          SPWebApplication "APPLICATION_SpsWebApplication_$($spWebApp.Name)" {
            DependsOn               = '[SPManagedMetaDataServiceApp]APPLICATION_SpsSvcAppManagedMetadataServiceApp'
            PsDscRunAsCredential    = $SETUP
            Name                    = "$($spWebApp.Name)"
            ApplicationPool         = "$($spWebApp.ApplicationPool)"
            ApplicationPoolAccount  = $IISAPP.UserName
            AllowAnonymous          = $false
            DatabaseName            = "$($spWebApp.ContentDBName)"
            DatabaseServer          = $sqlAliasWEB.ServerAlias
            WebAppUrl               = "$($spWebApp.Url)"
            HostHeader              = "$($spWebApp.HostHeader)"
            Ensure                  = 'Present'
            Path                    = "$($spWebApp.Path)"
            Port                    = $spWebApp.Port
            CertificateThumbprint   = "$($getSPCertificate.Thumbprint)"
            UseServerNameIndication = $true
          }
        }
        #Configure SharePoint Designer Settings
        SPDesignerSettings "APPLICATION_SpsWebAppDesignerSettings_$($spWebApp.Name)" {
          DependsOn                              = "[SPWebApplication]APPLICATION_SpsWebApplication_$($spWebApp.Name)"
          PsDscRunAsCredential                   = $SETUP
          SettingsScope                          = 'WebApplication'
          AllowSharePointDesigner                = $False
          AllowDetachPagesFromDefinition         = $False
          AllowCustomiseMasterPage               = $False
          WebAppUrl                              = $mySiteHostLocation
          AllowCreateDeclarativeWorkflow         = $False
          AllowSavePublishDeclarativeWorkflow    = $False
          AllowSaveDeclarativeWorkflowAsTemplate = $False
          AllowManageSiteURLStructure            = $False
        }
        #Cache Account Settings for SPWebApplication
        SPCacheAccounts "APPLICATION_SpsWebAppCacheAccounts_$($spWebApp.Name)" {
          DependsOn            = "[SPWebApplication]APPLICATION_SpsWebApplication_$($spWebApp.Name)"
          PsDscRunAsCredential = $SETUP
          WebAppUrl            = "$($spWebApp.Url)"
          SuperUserAlias       = $superUserServiceAccount.UserName
          SuperReaderAlias     = $superReaderServiceAccount.UserName
        }
        #Configure SharePoint Web Application Policies Permissions
        SPWebAppPolicy "APPLICATION_SpsWebAppPolicy_$($spWebApp.Name)" {
          DependsOn            = "[SPWebApplication]APPLICATION_SpsWebApplication_$($spWebApp.Name)"
          PsDscRunAsCredential = $SETUP
          WebAppUrl            = "$($spWebApp.Url)"
          MembersToInclude     = @(
            @(MSFT_SPWebPolicyPermissions {
                Username           = $Content.UserName
                PermissionLevel    = 'Full Read'
                ActAsSystemAccount = $false
              }
            )
            @(MSFT_SPWebPolicyPermissions {
                Username        = $SETUP.UserName
                PermissionLevel = 'Full Control'
                IdentityType    = 'Claims'
              }
            )
            @(MSFT_SPWebPolicyPermissions {
                Username        = $ADSETUP.UserName
                PermissionLevel = 'Full Control'
                IdentityType    = 'Claims'
              }
            )
          )
        }
        # Default zone authentication of the web application. Forms Based Authentication (FormsAuth) and
        # Kerberos (Authentication = 'Kerberos') both need SPWebAppAuthentication, which has one resource
        # per web application: when both are set, the Windows authentication of the FBA zone is Kerberos.
        # Without either, the web application keeps the NTLM claims authentication created with it.
        $spWebAppKerberos = ($spWebAppAuthentication[$spWebApp.Name] -eq 'Kerberos')
        $spWebAppWindowsAuthMethod = if ($spWebAppKerberos) { 'Kerberos' } else { 'NTLM' }
        # If Forms Based Authentication is enabled for the web application, configure it
        if ($spWebApp.FormsAuth) {
          SPWebAppAuthentication "APPLICATION_SpsWebApplicationFBA_$($spWebApp.Name)" {
            DependsOn            = "[SPWebApplication]APPLICATION_SpsWebApplication_$($spWebApp.Name)"
            PsDscRunAsCredential = $SETUP
            WebAppUrl            = "$($spWebApp.Url)"
            Default              = @(
              MSFT_SPWebAppAuthenticationMode {
                AuthenticationMethod = 'FBA'
                MembershipProvider   = 'FBAMembershipProvider'
                RoleProvider         = 'FBARoleProvider'
              }
              MSFT_SPWebAppAuthenticationMode {
                AuthenticationMethod = 'WindowsAuthentication'
                WindowsAuthMethod    = $spWebAppWindowsAuthMethod
              }
            )
          }
        }
        elseif ($spWebAppKerberos) {
          # Windows authentication of the Default zone with Kerberos instead of NTLM. The SPNs are
          # registered by CfgAppPdc on the IISAPP account, not checked here (see wiki/Configuration.md).
          SPWebAppAuthentication "APPLICATION_SpsWebApplicationKerberos_$($spWebApp.Name)" {
            DependsOn            = "[SPWebApplication]APPLICATION_SpsWebApplication_$($spWebApp.Name)"
            PsDscRunAsCredential = $SETUP
            WebAppUrl            = "$($spWebApp.Url)"
            Default              = @(
              MSFT_SPWebAppAuthenticationMode {
                AuthenticationMethod = 'WindowsAuthentication'
                WindowsAuthMethod    = 'Kerberos'
              }
            )
          }
        }
        #SharePoint outgoing email settings for web application
        SPOutgoingEmailSettings "APPLICATION_OutgoingEmai_$($spWebApp.Name)" {
          DependsOn            = "[SPWebApplication]APPLICATION_SpsWebApplication_$($spWebApp.Name)"
          PsDscRunAsCredential = $SETUP
          WebAppUrl            = "$($spWebApp.Url)"
          CharacterSet         = $ConfigurationData.NonNodeData.SharePoint.MailSettings.CharacterSet
          SMTPServer           = $ConfigurationData.NonNodeData.SharePoint.MailSettings.SMTPServer
          ReplyToAddress       = $ConfigurationData.NonNodeData.SharePoint.MailSettings.ReplyToAddress
          FromAddress          = $ConfigurationData.NonNodeData.SharePoint.MailSettings.FromAddress
        }
        # Add SharePoint managed path if needed
        if (($spWebApp.ManagedPath).Count -ne 0) {
          foreach ($spManagedPath in $spWebApp.ManagedPath) {
            SPManagedPath "APPLICATION_SPSWebAppManagedPath_$($spManagedPath.Name)" {
              DependsOn            = "[SPWebApplication]APPLICATION_SpsWebApplication_$($spWebApp.Name)"
              PsDscRunAsCredential = $SETUP
              Ensure               = 'Present'
              Explicit             = $spManagedPath.Explicit
              HostHeader           = $spManagedPath.HostHeader
              WebAppUrl            = "$($spWebApp.Url)"
              RelativeUrl          = $spManagedPath.RelativeUrl
            }
          }
        }
        # Add SharePoint Sites to create if needed
        if (($spWebApp.Sites).Count -ne 0) {
          foreach ($spSite in $spWebApp.Sites) {
            #Set WarningSiteCount and MaximumSiteCount for Content Database of each Site Collection
            SPContentDatabase "APPLICATION_SpsWebApp_$($spSite.ContentDatabase)" {
              DependsOn            = "[SPWebApplication]APPLICATION_SpsWebApplication_$($spWebApp.Name)"
              PsDscRunAsCredential = $SETUP
              Ensure               = 'Present'
              Name                 = "$($spSite.ContentDatabase)"
              DatabaseServer       = $sqlAliasWEB.ServerAlias
              WebAppUrl            = "$($spWebApp.Url)"
              WarningSiteCount     = 0
              MaximumSiteCount     = 1
            }
            if ($spSite.HostHeaderWebApplication) {
              SPSite "APPLICATION_SpsWebAppSite_$($spSite.Name)" {
                DependsOn                = "[SPWebApplication]APPLICATION_SpsWebApplication_$($spWebApp.Name)", "[SPContentDatabase]APPLICATION_SpsWebApp_$($spSite.ContentDatabase)"
                PsDscRunAsCredential     = $SETUP
                Url                      = $spSite.Url
                OwnerAlias               = $FARM.UserName
                Name                     = $spSite.Name
                Template                 = $spSite.Template
                Language                 = $spSite.Language
                ContentDatabase          = $spSite.ContentDatabase
                HostHeaderWebApplication = "$($spWebApp.Url)"
              }
            }
            else {
              SPSite "APPLICATION_SpsWebAppSite_$($spSite.Name)" {
                DependsOn            = "[SPWebApplication]APPLICATION_SpsWebApplication_$($spWebApp.Name)", "[SPContentDatabase]APPLICATION_SpsWebApp_$($spSite.ContentDatabase)"
                PsDscRunAsCredential = $SETUP
                Url                  = $spSite.Url
                OwnerAlias           = $FARM.UserName
                Name                 = $spSite.Name
                Template             = $spSite.Template
                Language             = $spSite.Language
                ContentDatabase      = $spSite.ContentDatabase
              }
            }
          }
        }
      }
      # Add App Management Service Application and subscription settings Service Application
      SPAppManagementServiceApp APPLICATION_SpsSvcAppAppManagementServiceApp {
        DependsOn            = '[SPFarm]APPLICATION_SpsCreateSPFarm', '[SqlAlias]MIDDLEWARE_SqlAlias_SERVICES'
        PsDscRunAsCredential = $SETUP
        Name                 = $ConfigurationData.NonNodeData.SharePoint.Services.AppManagementService.Name
        ProxyName            = $ConfigurationData.NonNodeData.SharePoint.Services.AppManagementService.Name
        ApplicationPool      = $ConfigurationData.NonNodeData.SharePoint.ServiceAppPoolName
        DatabaseServer       = $sqlAliasSVC.ServerAlias
        DatabaseName         = $ConfigurationData.NonNodeData.SharePoint.Services.AppManagementService.DatabaseName
        Ensure               = 'Present'
      }
      # Add SharePoint User Profile Service Application
      SPUserProfileServiceApp APPLICATION_SpsSvcAppUserProfileServiceApp {
        DependsOn            = '[SPFarm]APPLICATION_SpsCreateSPFarm', '[SqlAlias]MIDDLEWARE_SqlAlias_SERVICES', "[SPSite]APPLICATION_SpsWebAppSite_MySiteHost"
        PsDscRunAsCredential = $SETUP
        Name                 = $uspSvcAppName
        ProxyName            = $uspSvcAppName
        ApplicationPool      = $ConfigurationData.NonNodeData.SharePoint.ServiceAppPoolName
        MySiteHostLocation   = $mySiteHostLocation
        ProfileDBName        = $ConfigurationData.NonNodeData.SharePoint.Services.UserProfile.ProfileDBName
        ProfileDBServer      = $sqlAliasSVC.ServerAlias
        SocialDBName         = $ConfigurationData.NonNodeData.SharePoint.Services.UserProfile.SocialDBName
        SocialDBServer       = $sqlAliasSVC.ServerAlias
        SyncDBName           = $ConfigurationData.NonNodeData.SharePoint.Services.UserProfile.SyncDBName
        SyncDBServer         = $sqlAliasSVC.ServerAlias
        Ensure               = 'Present'
        NoILMUsed            = $true
      }
      # User Profile AD Import synchronization connection (optional; #86). Emitted
      # only when a SyncConnection block is declared. ConnectionCredentials resolves
      # the Secrets account named by SyncAccount (same pattern as cert passwords).
      # The kit targets SharePoint Subscription Edition only: SPUserProfileSyncConnection
      # forces the connection name to "<Forest with dots as dashes>" on SPSE and never
      # reconciles ExcludedOUs there, so Name is derived from Forest (not configurable)
      # and ExcludedOUs is not exposed — scope the import with IncludedOUs.
      $uspSyncConn = $ConfigurationData.NonNodeData.SharePoint.Services.UserProfile.SyncConnection
      if ($null -ne $uspSyncConn) {
        # SPUserProfileSyncConnection splits the credential UserName on '\' (domain\user),
        # so a UPN-form or container account compiles but fails at convergence. Fail fast.
        $uspSyncCred = (Get-Variable -Name $uspSyncConn.SyncAccount -ValueOnly)
        if ($uspSyncCred.UserName -notmatch '^[^\\]+\\[^\\]+$') {
          throw ("NonNodeData.SharePoint.Services.UserProfile.SyncConnection.SyncAccount '{0}' resolves to UserName '{1}', which is not in the required DOMAIN\user form expected by SPUserProfileSyncConnection." -f $uspSyncConn.SyncAccount, $uspSyncCred.UserName)
        }
        SPUserProfileSyncConnection APPLICATION_SpsSvcAppUserProfileSyncConnection {
          DependsOn             = '[SPUserProfileServiceApp]APPLICATION_SpsSvcAppUserProfileServiceApp'
          PsDscRunAsCredential  = $SETUP
          UserProfileService    = $uspSvcAppName
          Name                  = ($uspSyncConn.Forest -replace '\.', '-')
          Forest                = $uspSyncConn.Forest
          ConnectionCredentials = $uspSyncCred
          IncludedOUs           = $uspSyncConn.IncludedOUs
          ConnectionType        = 'ActiveDirectory'
          Ensure                = 'Present'
        }
      }
      # My Site quota template + dedicated personal-site content databases (optional; #90).
      # Emitted only when a MySite block is declared. The DB count and per-DB site limits are
      # computed from the supported SharePoint SE limits (200 GB / content DB) unless the admin
      # overrides them. SharePoint load-balances new personal sites across these databases.
      $mySiteCfg = $ConfigurationData.NonNodeData.SharePoint.Services.MySite
      if ($null -ne $mySiteCfg) {
        # Resolve the web application hosting the My Site host so the content databases
        # depend on it (they cannot be attached before the web application exists). It must be
        # the application that actually contains the configured My Site host collection,
        # otherwise the dedicated databases would attach to a different application than the one
        # CreatePersonalSite() provisions into.
        $msWebApp = $ConfigurationData.NonNodeData.SharePoint.WebApplications | Where-Object { $_.Url -eq $mySiteCfg.WebAppUrl } | Select-Object -First 1
        if ($null -eq $msWebApp) {
          throw ("NonNodeData.SharePoint.Services.MySite.WebAppUrl ({0}) does not match any declared WebApplications Url." -f $mySiteCfg.WebAppUrl)
        }
        $msWaUrl = $mySiteCfg.WebAppUrl.TrimEnd('/')
        $msHostUrl = "$mySiteHostLocation".TrimEnd('/')
        if ($msHostUrl -ne $msWaUrl -and $msHostUrl -notlike ("{0}/*" -f $msWaUrl)) {
          throw ("NonNodeData.SharePoint.Services.MySite.WebAppUrl ({0}) is not the web application that hosts the My Site host location ({1})." -f $mySiteCfg.WebAppUrl, $mySiteHostLocation)
        }
        $msQuotaMaxMB = [uint32]$mySiteCfg.QuotaMaxMB
        $msQuotaWarnMB = if ($null -ne $mySiteCfg.QuotaWarningMB) { [uint32]$mySiteCfg.QuotaWarningMB } else { [uint32][math]::Floor($msQuotaMaxMB * 0.9) }
        $msMaxDBSizeMB = [uint32]$mySiteCfg.MaxDBSizeGB * 1024
        if ($msQuotaMaxMB -gt $msMaxDBSizeMB) {
          throw ("NonNodeData.SharePoint.Services.MySite.QuotaMaxMB ({0} MB) exceeds MaxDBSizeGB ({1} GB): a single My Site cannot fit in a content database." -f $msQuotaMaxMB, $mySiteCfg.MaxDBSizeGB)
        }
        if ($msQuotaWarnMB -gt $msQuotaMaxMB) {
          throw ("NonNodeData.SharePoint.Services.MySite.QuotaWarningMB ({0} MB) exceeds QuotaMaxMB ({1} MB): SPQuotaTemplate rejects a warning above the maximum." -f $msQuotaWarnMB, $msQuotaMaxMB)
        }
        if ([int]$mySiteCfg.MaxDBSizeGB -gt 200) {
          Write-Warning ("NonNodeData.SharePoint.Services.MySite.MaxDBSizeGB is {0} GB, above the supported general-usage content database size of 200 GB." -f $mySiteCfg.MaxDBSizeGB)
        }
        # Per-DB maximum personal sites (by storage), capped at the supported 10000 limit.
        $msMaxSiteCount = if ($null -ne $mySiteCfg.MaximumSiteCount) { [uint32]$mySiteCfg.MaximumSiteCount } else { [uint32][math]::Floor($msMaxDBSizeMB / $msQuotaMaxMB) }
        if ($msMaxSiteCount -lt 1) {
          throw 'NonNodeData.SharePoint.Services.MySite.MaximumSiteCount must be a positive value (a content database must hold at least one personal site).'
        }
        if ($msMaxSiteCount -gt 10000) {
          Write-Warning ("Computed My Site MaximumSiteCount {0} exceeds the supported 10000 personal sites per content database; capping at 10000." -f $msMaxSiteCount)
          $msMaxSiteCount = 10000
        }
        $msWarnSiteCount = if ($null -ne $mySiteCfg.WarningSiteCount) { [uint32]$mySiteCfg.WarningSiteCount } else { [uint32][math]::Floor($msMaxSiteCount * 0.9) }
        if ($msWarnSiteCount -gt $msMaxSiteCount) {
          throw ("NonNodeData.SharePoint.Services.MySite.WarningSiteCount ({0}) exceeds MaximumSiteCount ({1}): the warning threshold could never be reached." -f $msWarnSiteCount, $msMaxSiteCount)
        }
        # Number of databases: enough to hold UserCount personal sites, by storage AND by the
        # per-DB site capacity (the latter matters once MaximumSiteCount is floored/capped).
        $msStorageDBs = [int][math]::Ceiling(([double]$mySiteCfg.UserCount * $msQuotaMaxMB) / $msMaxDBSizeMB)
        $msCapacityDBs = [int][math]::Ceiling([double]$mySiteCfg.UserCount / $msMaxSiteCount)
        $msNumDBs = if ($null -ne $mySiteCfg.NumberOfDatabases) {
          $msNumDBsOverride = [int]$mySiteCfg.NumberOfDatabases
          if ($msNumDBsOverride -lt 1) {
            throw ("NonNodeData.SharePoint.Services.MySite.NumberOfDatabases ({0}) must be a positive value." -f $mySiteCfg.NumberOfDatabases)
          }
          $msNumDBsOverride
        }
        else {
          [math]::Max([math]::Max($msStorageDBs, $msCapacityDBs), 1)
        }

        SPQuotaTemplate APPLICATION_SpsMySiteQuotaTemplate {
          DependsOn            = '[SPFarm]APPLICATION_SpsCreateSPFarm'
          PsDscRunAsCredential = $SETUP
          Name                 = $mySiteCfg.QuotaTemplateName
          StorageMaxInMB       = $msQuotaMaxMB
          StorageWarningInMB   = $msQuotaWarnMB
          Ensure               = 'Present'
        }
        foreach ($msIndex in 1..$msNumDBs) {
          $msDbName = '{0}{1:D2}' -f $mySiteCfg.DatabaseNamePrefix, $msIndex
          SPContentDatabase "APPLICATION_SpsMySiteContentDB_$msIndex" {
            DependsOn            = '[SPFarm]APPLICATION_SpsCreateSPFarm', '[SqlAlias]MIDDLEWARE_SqlAlias_CONTENT', "[SPWebApplication]APPLICATION_SpsWebApplication_$($msWebApp.Name)"
            PsDscRunAsCredential = $SETUP
            Name                 = $msDbName
            DatabaseServer       = $sqlAliasWEB.ServerAlias
            WebAppUrl            = $mySiteCfg.WebAppUrl
            MaximumSiteCount     = $msMaxSiteCount
            WarningSiteCount     = $msWarnSiteCount
            Ensure               = 'Present'
          }
        }
      }
      #Manage Managed Metadata Service Application Permissions
      $membersToIncludeMMS = @()
      $membersToIncludeMMS += MSFT_SPServiceAppSecurityEntry {
        Username     = $FARM.UserName
        AccessLevels = 'Full Access to Term Store'
      }
      $membersToIncludeMMS += MSFT_SPServiceAppSecurityEntry {
        Username     = $SETUP.UserName
        AccessLevels = 'Full Access to Term Store'
      }
      SPServiceAppSecurity APPLICATION_ServiceAppSecurity_MMS_SharingPermissions {
        DependsOn            = '[SPManagedMetaDataServiceApp]APPLICATION_SpsSvcAppManagedMetadataServiceApp'
        ServiceAppName       = $mmsSvcAppName
        SecurityType         = 'SharingPermissions'
        MembersToInclude     = $membersToIncludeMMS
        PsDscRunAsCredential = $SETUP
      }
      #Manage User Profile Service Application Permissions
      $membersToIncludeUSP = @()
      $membersToIncludeUSP += MSFT_SPServiceAppSecurityEntry {
        Username     = $FARM.UserName
        AccessLevels = 'Full Control'
      }
      $membersToIncludeUSP += MSFT_SPServiceAppSecurityEntry {
        Username     = $Content.UserName
        AccessLevels = 'Full Control'
      }
      $membersToIncludeUSP += MSFT_SPServiceAppSecurityEntry {
        Username     = $IISAPP.UserName
        AccessLevels = 'Full Control'
      }
      $membersToIncludeUSP += MSFT_SPServiceAppSecurityEntry {
        Username     = $SETUP.UserName
        AccessLevels = 'Full Control'
      }
      $svcSecurityTypes = @('SharingPermissions', 'Administrators')
      foreach ($svcSecurityType in $svcSecurityTypes) {
        SPServiceAppSecurity ('APPLICATION_ServiceAppSecurity_USP_' + $svcSecurityType) {
          DependsOn            = '[SPUserProfileServiceApp]APPLICATION_SpsSvcAppUserProfileServiceApp'
          ServiceAppName       = $uspSvcAppName
          SecurityType         = $svcSecurityType
          MembersToInclude     = $membersToIncludeUSP
          PsDscRunAsCredential = $SETUP
        }
      }
      # Add Subscription Settings Service Application
      SPSubscriptionSettingsServiceApp APPLICATION_SpsSvcAppSubscriptionSettingsServiceApp {
        DependsOn            = '[SPFarm]APPLICATION_SpsCreateSPFarm', '[SqlAlias]MIDDLEWARE_SqlAlias_SERVICES'
        PsDscRunAsCredential = $SETUP
        Name                 = $ConfigurationData.NonNodeData.SharePoint.Services.SubscriptionSettingsService.Name
        ApplicationPool      = $ConfigurationData.NonNodeData.SharePoint.ServiceAppPoolName
        DatabaseServer       = $sqlAliasSVC.ServerAlias
        DatabaseName         = $ConfigurationData.NonNodeData.SharePoint.Services.SubscriptionSettingsService.DatabaseName
        Ensure               = 'Present'
      }
      #Set App Catalog URL for App Management Service Application
      SPAppCatalog APPLICATION_SpsSvcMainAppCatalog {
        DependsOn            = '[SPAppManagementServiceApp]APPLICATION_SpsSvcAppAppManagementServiceApp'
        SiteUrl              = $ConfigurationData.NonNodeData.SharePoint.Services.AppManagementService.AppCatalogUrl
        PsDscRunAsCredential = $SETUP
      }
      # Office Online Server integration (trust + WOPI binding + suppression settings) is
      # only provisioned when the farm actually declares an OOS node. Skipping it on an
      # OOS-less farm avoids referencing NonNodeData.OOS / the OfficeOnlineCert that such a
      # farm does not declare, and prevents pushing a WOPI binding to a non-existent server.
      if ($hasOOSNode) {
        #Initialize variables for Office Online Server configuration
        $oosCertInfo = $ConfigurationData.NonNodeData.ADC.certificates | Where-Object -FilterScript { $_.Name -eq 'OfficeOnlineCert' }
        # Add Office Online Server Certificate in SPTrustedRootAuthority
        SPTrustedRootAuthority APPLICATION_AddOOSTrustedRootAuthority {
          DependsOn            = '[SPFarm]APPLICATION_SpsCreateSPFarm'
          Name                 = 'OOS'
          CertificateFilePath  = "$($oosCertInfo.CertPath)"
          Ensure               = 'Present'
          PsDscRunAsCredential = $ADSETUP
        }
        #OfficeOnlineServer | Add WOPIBINDING
        SPOfficeOnlineServerBinding APPLICATION_CreateWOPIBinding {
          DependsOn            = "[SPTrustedRootAuthority]APPLICATION_AddOOSTrustedRootAuthority"
          PsDscRunAsCredential = $SETUP
          DnsName              = "$($ConfigurationData.NonNodeData.OOS.URL)"
          Ensure               = 'Present'
          Zone                 = 'External-HTTPS'
        }
        #OfficeOnlineServer | Remove PDF file type
        SPOfficeOnlineServerSupressionSettings APPLICATION_OOSRemovePDFExtension {
          DependsOn            = '[SPOfficeOnlineServerBinding]APPLICATION_CreateWOPIBinding'
          PsDscRunAsCredential = $SETUP
          Ensure               = 'Present'
          Extension            = 'pdf'
          Actions              = 'edit', 'view'
        }
      }
      # Configure Service Account for Search Service and Search Host Controller Service
      SPServiceIdentity APPLICATION_SpsSvcAppSearchService {
        DependsOn            = '[SPFarm]APPLICATION_SpsCreateSPFarm'
        PsDscRunAsCredential = $SETUP
        Name                 = 'SharePoint Server Search'
        ManagedAccount       = "$($SEARCH.UserName)"
      }
      SPServiceIdentity APPLICATION_SpsSvcAppSearchHostController {
        DependsOn            = '[SPFarm]APPLICATION_SpsCreateSPFarm'
        PsDscRunAsCredential = $SETUP
        Name                 = 'Search Host Controller Service'
        ManagedAccount       = "$($SEARCH.UserName)"
      }
      Log APPLICATION_SPSMaster_Completed {
        #The message below gets written to the Microsoft-Windows-Desired State Configuration/Analytic log
        Message   = 'SharePoint Master Configuration Completed'
        DependsOn = '[SPAppCatalog]APPLICATION_SpsSvcMainAppCatalog'
      }
    }

    #For All SharePoint servers NON MASTER
    # Selector: match nodes that have IsSPSServer set AND IsMaster either absent or explicitly $false.
    # Using `-not $_.IsMaster` rather than `$_.IsMaster -eq $false`, because `$null -eq $false` is
    # $False in PowerShell, so the old form would silently drop nodes whose IsMaster key is missing.
    Node $AllNodes.Where{ ($_.IsSPSServer) -and (-not $_.IsMaster) }.NodeName {
      # Join only once the master has created the farm; waiting for SPSMaster_Completed would deadlock with the search topology wait (#74).
      WaitForAll PROCESS_SpsWaitForFarmCreated {
        PsDscRunAsCredential = $SETUP
        ResourceName         = '[Log]APPLICATION_SPSFarmCreated_Completed'
        NodeName             = $SPSMaster
        RetryIntervalSec     = 60
        RetryCount           = 180
      }
      #New SPFarm Object
      $sqlAliasADM = $ConfigurationData.NonNodeData.SQLAlias | Where-Object -FilterScript { $_.Name -eq 'ADMIN' }
      # DatabaseServerCertificateHostName is validated by MSFT_SPFarm with
      # [ValidateNotNullOrEmpty()], so it must be OMITTED entirely when no host name is
      # configured (the default 'Optional' level) — passing an empty string fails at apply.
      # DSC resource keywords cannot be splatted, so the SPFarm block is emitted with or
      # without the property depending on whether a host name was supplied.
      if ([string]::IsNullOrWhiteSpace($sqlDbCertHostName)) {
        SPFarm APPLICATION_SpsJoinSPFarm {
          DependsOn                    = '[SqlAlias]MIDDLEWARE_SqlAlias_ADMIN', '[SPProductUpdate]APPLICATION_SpsCumulativeUpdateUberInstallation', '[WaitForAll]PROCESS_SpsWaitForFarmCreated'
          PsDscRunAsCredential         = $SETUP
          Ensure                       = 'Present'
          IsSingleInstance             = 'Yes'
          DatabaseServer               = $sqlAliasADM.ServerAlias
          FarmConfigDatabaseName       = "$($ConfigurationData.NonNodeData.SharePoint.FarmConfigDatabaseName)"
          Passphrase                   = $PassPhrase
          FarmAccount                  = $FARM
          AdminContentDatabaseName     = "$($ConfigurationData.NonNodeData.SharePoint.AdminContentDatabaseName)"
          CentralAdministrationPort    = "$($ConfigurationData.NonNodeData.SharePoint.CentralAdministrationPort)"
          RunCentralAdmin              = $false
          ServerRole                   = $Node.SPServerRole
          DatabaseConnectionEncryption = $sqlDbConnectionEncryption
        }
      }
      else {
        SPFarm APPLICATION_SpsJoinSPFarm {
          DependsOn                         = '[SqlAlias]MIDDLEWARE_SqlAlias_ADMIN', '[SPProductUpdate]APPLICATION_SpsCumulativeUpdateUberInstallation', '[WaitForAll]PROCESS_SpsWaitForFarmCreated'
          PsDscRunAsCredential              = $SETUP
          Ensure                            = 'Present'
          IsSingleInstance                  = 'Yes'
          DatabaseServer                    = $sqlAliasADM.ServerAlias
          FarmConfigDatabaseName            = "$($ConfigurationData.NonNodeData.SharePoint.FarmConfigDatabaseName)"
          Passphrase                        = $PassPhrase
          FarmAccount                       = $FARM
          AdminContentDatabaseName          = "$($ConfigurationData.NonNodeData.SharePoint.AdminContentDatabaseName)"
          CentralAdministrationPort         = "$($ConfigurationData.NonNodeData.SharePoint.CentralAdministrationPort)"
          RunCentralAdmin                   = $false
          ServerRole                        = $Node.SPServerRole
          DatabaseConnectionEncryption      = $sqlDbConnectionEncryption
          DatabaseServerCertificateHostName = $sqlDbCertHostName
        }
      }
      #Distributed Cache Service Configuration
      if ($null -eq $Node.CacheSize) {
        $dcCacheSizeInMB = 1024
      }
      else {
        $dcCacheSizeInMB = $Node.CacheSize
      }
      if ($Node.IsAFCache) {
        # Cache node: provision the instance. ServerProvisionOrder serialises across cache nodes.
        SPDistributedCacheService APPLICATION_SpsEnableDistributedCache {
          DependsOn            = '[SPFarm]APPLICATION_SpsJoinSPFarm'
          PsDscRunAsCredential = $SETUP
          Name                 = 'AppFabricCachingService'
          Ensure               = 'Present'
          CacheSizeInMB        = $dcCacheSizeInMB
          ServiceAccount       = $IISAPP.UserName
          CreateFirewallRules  = $true
          ServerProvisionOrder = $dcServers
        }
      }
      else {
        # Non-cache node: ensure no Distributed Cache instance is running here.
        SPDistributedCacheService APPLICATION_SpsEnableDistributedCache {
          DependsOn            = '[SPFarm]APPLICATION_SpsJoinSPFarm'
          PsDscRunAsCredential = $SETUP
          Name                 = 'AppFabricCachingService'
          Ensure               = 'Absent'
          CacheSizeInMB        = $dcCacheSizeInMB
          ServiceAccount       = $IISAPP.UserName
          CreateFirewallRules  = $false
        }
      }
      Log APPLICATION_SPSNoMaster_Completed {
        #The message below gets written to the Microsoft-Windows-Desired State Configuration/Analytic log
        Message   = '[SPFarm]Join SharePoint Farm Completed'
        DependsOn = '[SPFarm]APPLICATION_SpsJoinSPFarm'
      }
    }

    #For All SharePoint servers SEARCH MASTER
    Node $SPSSearchMaster {
      # Initialize the SQL Server Alias variable for the Search Service
      $searchCenterUrl = $ConfigurationData.NonNodeData.SharePoint.Services.SearchService.SearchCenterUrl
      $sqlAliasSCH = $ConfigurationData.NonNodeData.SQLAlias | Where-Object -FilterScript { $_.Name -eq 'SEARCH' }
      # Secondary search nodes must have joined the farm before the topology assigns
      # search components to them, otherwise "the search service instance is not online
      # on server <node>". They join as non-master, raising SPSNoMaster_Completed.
      $otherSearchNodes = $AllNodes.Where{ $_.IsSPSServer -and $_.SPServerRole -in @('Search', 'ApplicationWithSearch') -and (-not $_.IsMaster) -and $_.NodeName -ne $SPSSearchMaster }.NodeName
      if ($Node.IsMaster) {
        $dependsOnForSearchApp = '[Log]APPLICATION_SPSMaster_Completed'
      }
      else {
        # Default branch: non-master Search node depends on the join-farm log raised in the non-master Node block.
        $dependsOnForSearchApp = '[Log]APPLICATION_SPSNoMaster_Completed'
      }
      #Define CrawlSchedules for User Profile Content Source
      $CrawlSchedules = @{
        EverySundayAt6AM = @{
          ScheduleType                  = "Weekly"
          StartHour                     = '6'
          StartMinute                   = '0'
          CrawlScheduleRunEveryInterval = '1'
          CrawlScheduleDaysOfWeek       = 'Sunday'
        }
        Every15Min       = @{
          ScheduleType                  = "Daily"
          StartHour                     = '6'
          StartMinute                   = '0'
          CrawlScheduleRunEveryInterval = '1'
          CrawlScheduleRepeatInterval   = '15'
          CrawlScheduleRepeatDuration   = '960'
        }
      }
      # Add SharePoint Search Service Application
      SPSearchServiceApp APPLICATION_SpsSvcAppSearchServiceApp {
        DependsOn                   = $dependsOnForSearchApp
        PsDscRunAsCredential        = $SETUP
        ApplicationPool             = $ConfigurationData.NonNodeData.SharePoint.ServiceAppPoolName
        Name                        = $ConfigurationData.NonNodeData.SharePoint.Services.SearchService.Name
        ProxyName                   = $ConfigurationData.NonNodeData.SharePoint.Services.SearchService.Name
        DatabaseName                = $ConfigurationData.NonNodeData.SharePoint.Services.SearchService.DatabaseName
        DatabaseServer              = $sqlAliasSCH.ServerAlias
        DefaultContentAccessAccount = $Content
        Ensure                      = 'Present'
        SearchCenterUrl             = $searchCenterUrl
      }
      # Add Permissions on SharePoint Search Service Application
      $membersToIncludeUSP = @()
      $membersToIncludeUSP += MSFT_SPServiceAppSecurityEntry {
        Username     = "$($FARM.UserName)"
        AccessLevels = 'Full Control'
      }
      $membersToIncludeUSP += MSFT_SPServiceAppSecurityEntry {
        Username     = "$($SETUP.UserName)"
        AccessLevels = 'Full Control'
      }

      $schSecurityTypes = @('SharingPermissions', 'Administrators')
      foreach ($schSecurityType in $schSecurityTypes) {
        SPServiceAppSecurity ('APPLICATION_ServiceAppSecurity_SCH_' + $schSecurityType) {
          DependsOn            = '[SPSearchServiceApp]APPLICATION_SpsSvcAppSearchServiceApp'
          ServiceAppName       = $ConfigurationData.NonNodeData.SharePoint.Services.SearchService.Name
          SecurityType         = $schSecurityType
          MembersToInclude     = $membersToIncludeUSP
          PsDscRunAsCredential = $SETUP
        }
      }
      # Add SharePoint Search Service Application Topology
      # The component filters accept both the dedicated 'Search' MinRole and the combined
      # 'ApplicationWithSearch' MinRole, so a single Application+Search node (2-server farm)
      # populates the topology just like a dedicated Search node does.
      $searchTopoDependsOn = @('[SPSearchServiceApp]APPLICATION_SpsSvcAppSearchServiceApp')
      if ($otherSearchNodes) {
        # Gate the topology on the secondary search nodes' farm join to avoid the race.
        WaitForAll PROCESS_SpsWaitForSearchNodesJoin {
          PsDscRunAsCredential = $SETUP
          ResourceName         = '[Log]APPLICATION_SPSNoMaster_Completed'
          NodeName             = $otherSearchNodes
          RetryIntervalSec     = 60
          RetryCount           = 180
        }
        $searchTopoDependsOn += '[WaitForAll]PROCESS_SpsWaitForSearchNodesJoin'
      }
      SPSearchTopology APPLICATION_SpsSvcSearchTopo {
        DependsOn               = $searchTopoDependsOn
        PsDscRunAsCredential    = $SETUP
        ServiceAppName          = $ConfigurationData.NonNodeData.SharePoint.Services.SearchService.Name
        Admin                   = $AllNodes.Where{ $_.IsSPSServer -and $_.SPServerRole -in @('Search', 'ApplicationWithSearch') -and $_.IsSrcAdmin }.Nodename
        Crawler                 = $AllNodes.Where{ $_.IsSPSServer -and $_.SPServerRole -in @('Search', 'ApplicationWithSearch') -and $_.IsSrcCrawl }.Nodename
        ContentProcessing       = $AllNodes.Where{ $_.IsSPSServer -and $_.SPServerRole -in @('Search', 'ApplicationWithSearch') -and $_.IsCntProc }.Nodename
        AnalyticsProcessing     = $AllNodes.Where{ $_.IsSPSServer -and $_.SPServerRole -in @('Search', 'ApplicationWithSearch') -and $_.IsSrcAnalyt }.Nodename
        QueryProcessing         = $AllNodes.Where{ $_.IsSPSServer -and $_.SPServerRole -in @('Search', 'ApplicationWithSearch') -and $_.IsSrcQuery }.Nodename
        IndexPartition          = $AllNodes.Where{ $_.IsSPSServer -and $_.SPServerRole -in @('Search', 'ApplicationWithSearch') -and $_.IsIndexPart }.Nodename
        FirstPartitionDirectory = "$($ConfigurationData.NonNodeData.Drives.Data)\$($ConfigurationData.NonNodeData.SharePoint.Services.SearchService.Topology.FirstPartitionDirectory)"
      }
      # Add SharePoint Search content sources
      SPSearchContentSource APPLICATION_SpsSvcSearchContentSourceSPSites {
        DependsOn            = '[SPSearchTopology]APPLICATION_SpsSvcSearchTopo'
        PsDscRunAsCredential = $SETUP
        Ensure               = 'Present'
        ContentSourceType    = 'SharePoint'
        ServiceAppName       = $ConfigurationData.NonNodeData.SharePoint.Services.SearchService.Name
        Addresses            = $ConfigurationData.NonNodeData.SharePoint.Services.SearchService.ContentSources.LocalSharePointsites.StartAddresses
        ContinuousCrawl      = $ConfigurationData.NonNodeData.SharePoint.Services.SearchService.ContentSources.LocalSharePointsites.ContinuousCrawl
        Name                 = $ConfigurationData.NonNodeData.SharePoint.Services.SearchService.ContentSources.LocalSharePointsites.Name
        Priority             = 'Normal'
        CrawlSetting         = 'CrawlVirtualServers'
      }
      # Add SharePoint Search content sources
      SPSearchContentSource APPLICATION_SpsSvcSearchContentSourceProfile {
        DependsOn            = '[SPSearchTopology]APPLICATION_SpsSvcSearchTopo'
        PsDscRunAsCredential = $SETUP
        Ensure               = 'Present'
        ContentSourceType    = 'SharePoint'
        ServiceAppName       = $ConfigurationData.NonNodeData.SharePoint.Services.SearchService.Name
        IncrementalSchedule  = MSFT_SPSearchCrawlSchedule {
          ScheduleType                  = $CrawlSchedules.Every15Min.ScheduleType
          StartHour                     = $CrawlSchedules.Every15Min.StartHour
          StartMinute                   = $CrawlSchedules.Every15Min.StartMinute
          CrawlScheduleRunEveryInterval = $CrawlSchedules.Every15Min.CrawlScheduleRunEveryInterval
          CrawlScheduleRepeatInterval   = $CrawlSchedules.Every15Min.CrawlScheduleRepeatInterval
          CrawlScheduleRepeatDuration   = $CrawlSchedules.Every15Min.CrawlScheduleRepeatDuration
        }
        FullSchedule         = MSFT_SPSearchCrawlSchedule {
          ScheduleType                  = $CrawlSchedules.EverySundayAt6AM.ScheduleType
          StartHour                     = $CrawlSchedules.EverySundayAt6AM.StartHour
          StartMinute                   = $CrawlSchedules.EverySundayAt6AM.StartMinute
          CrawlScheduleRunEveryInterval = $CrawlSchedules.EverySundayAt6AM.CrawlScheduleRunEveryInterval
          CrawlScheduleDaysOfWeek       = $CrawlSchedules.EverySundayAt6AM.CrawlScheduleDaysOfWeek
        }
        Addresses            = $ConfigurationData.NonNodeData.SharePoint.Services.SearchService.ContentSources.SharePointProfile.StartAddresses
        Name                 = $ConfigurationData.NonNodeData.SharePoint.Services.SearchService.ContentSources.SharePointProfile.Name
        Priority             = 'Normal'
        CrawlSetting         = 'CrawlVirtualServers'
      }
      Log APPLICATION_SPSearchServiceApp_Completed {
        #The message below gets written to the Microsoft-Windows-Desired State Configuration/Analytic log
        Message   = '[SPSearchServiceApp]SharePoint Search Service App Configuration Completed'
        DependsOn = '[SPSearchContentSource]APPLICATION_SpsSvcSearchContentSourceProfile'
      }
    }

    #Workflow Manager registration, on the SharePoint master and declared last so that waiting for the SWM server delays nothing else
    Node $workflowNodes {
      $workflowDependsOn = @('[Log]APPLICATION_SPSMaster_Completed', '[Log]APPLICATION_SpsWorkflowClient_Completed')
      WaitForAll PROCESS_SpsWaitForWorkflowManagerFarm {
        PsDscRunAsCredential = $SETUP
        ResourceName         = '[Log]MIDDLEWARE_SWM_Completed'
        NodeName             = $swmWorkflow.ServerName
        RetryIntervalSec     = 60
        RetryCount           = 180
      }
      $workflowDependsOn += '[WaitForAll]PROCESS_SpsWaitForWorkflowManagerFarm'
      if ($spsNonMasterNodes.Count -gt 0) {
        WaitForAll PROCESS_SpsWaitForWorkflowClients {
          PsDscRunAsCredential = $SETUP
          ResourceName         = '[Log]APPLICATION_SpsWorkflowClient_Completed'
          NodeName             = $spsNonMasterNodes
          RetryIntervalSec     = 60
          RetryCount           = 180
        }
        $workflowDependsOn += '[WaitForAll]PROCESS_SpsWaitForWorkflowClients'
      }
      SPWorkflowService APPLICATION_SpsWorkflowService {
        DependsOn            = $workflowDependsOn
        PsDscRunAsCredential = $SETUP
        WorkflowHostUri      = $swmWorkflow.HostUri
        SPSiteUrl            = $swmWorkflow.SiteUrl
        AllowOAuthHttp       = [bool]$swmWorkflow.AllowOAuthHttp
      }
      Log APPLICATION_SpsWorkflow_Completed {
        Message   = '[SPWorkflowService]Workflow Manager registered in the SharePoint farm'
        DependsOn = '[SPWorkflowService]APPLICATION_SpsWorkflowService'
      }
    }

    #For All Office Online servers
    Node $AllNodes.Where{ ($_.IsOOSServer) }.NodeName {
      # Domain join is done by the init script (Add-DscNodeToDomain.ps1) before the pull,
      # like the SharePoint nodes — no Computer/JoinDomain or PendingReboot here (#77).
      Group AddSPSetupAccountToAdminGroup {
        GroupName            = "Administrators"
        Ensure               = "Present"
        MembersToInclude     = $Node.LocalAdmins
        Credential           = $ADSETUP
        PsDscRunAsCredential = $ADSETUP
      }
      #Initialize path variables.
      # Resolution is delegated to Resolve-ProductPaths so customers can override
      # NonNodeData.OOS.SourcePath / .DestinationPath / .Subfolders.* in their .psd1
      # without touching the configuration script. Defaults preserve the original layout:
      #   <SourcePath>\OOS  /  <Drives.Data>\SoftwarePackages\OOS  with BIN / LP / CU subfolders.
      $oosPaths = Resolve-ProductPaths `
        -ProductConfig    $ConfigurationData.NonNodeData.OOS `
        -SourceRoot       $ConfigurationData.NonNodeData.SourcePath `
        -DestinationRoot  (Join-NodePath $ConfigurationData.NonNodeData.Drives.Data 'SoftwarePackages') `
        -DefaultSubFolder 'OOS'
      #Install Office Online Server Prerequisites
      $requiredFeatures = @(
        'Web-Server', 'Web-Mgmt-Tools', 'Web-Mgmt-Console', 'Web-WebServer',
        'Web-Common-Http', 'Web-Default-Doc', 'Web-Static-Content', 'Web-Performance',
        'Web-Stat-Compression', 'Web-Dyn-Compression', 'Web-Security', 'Web-Filtering',
        'Web-Windows-Auth', 'Web-App-Dev', 'Web-Net-Ext45', 'Web-Asp-Net45',
        'Web-ISAPI-Ext', 'Web-ISAPI-Filter', 'Web-Includes',
        'Windows-Identity-Foundation', 'Server-Media-Foundation'
      )
      foreach ($feature in $requiredFeatures) {
        WindowsFeature "WindowsFeature-$feature" {
          Ensure = 'Present'
          Name   = $feature
        }
      }
      $prereqDependencies = $requiredFeatures | ForEach-Object -Process {
        return "[WindowsFeature]WindowsFeature-$_"
      }
      #IIS clean up
      $appPoolToRemove = @('.NET v2.0', '.NET v2.0 Classic', '.NET v4.5', '.NET v4.5 Classic', 'Classic .NET AppPool', 'DefaultAppPool')
      foreach ($appPool in $appPoolToRemove) {
        WebAppPool ('MIDDLEWARE_' + $appPool.Replace(' ', '')) {
          DependsOn = $prereqDependencies
          Ensure    = 'Absent'
          Name      = $appPool
        }
      }
      WebSite MIDDLEWARE_RemoveDefaultWebSite {
        DependsOn    = $prereqDependencies
        Ensure       = 'Absent'
        Name         = 'Default Web Site'
        PhysicalPath = 'C:\inetpub\wwwroot'
      }
      #Configure IIS logging
      File MIDDLEWARE_IIS-LogFolder {
        DependsOn       = $prereqDependencies
        Ensure          = 'Present'
        Type            = 'Directory'
        DestinationPath = "$($ConfigurationData.NonNodeData.Drives.Logs)\$($ConfigurationData.NonNodeData.IIS.LogFolder)"
      }
      IisLogging MIDDLEWARE_IIS-ConfigureLogFolder {
        DependsOn = '[File]MIDDLEWARE_IIS-LogFolder'
        LogPath   = "$($ConfigurationData.NonNodeData.Drives.Logs)\$($ConfigurationData.NonNodeData.IIS.LogFolder)"
      }

      #Configure IIS HTTPERR
      File MIDDLEWARE_IIS-LogFolderHTTPERR {
        DependsOn       = $prereqDependencies
        Ensure          = 'Present'
        Type            = 'Directory'
        DestinationPath = "$($ConfigurationData.NonNodeData.Drives.Logs)\$($ConfigurationData.NonNodeData.IIS.httpErrFolder)"
      }
      Registry MIDDLEWARE_IIS-RegLogFolderHTTPERR {
        DependsOn = '[File]MIDDLEWARE_IIS-LogFolderHTTPERR'
        Key       = 'HKEY_LOCAL_MACHINE\System\CurrentControlSet\Services\HTTP\Parameters'
        ValueName = 'ErrorLoggingDir'
        ValueType = 'String'
        ValueData = "$($ConfigurationData.NonNodeData.Drives.Logs)\$($ConfigurationData.NonNodeData.IIS.httpErrFolder)"
        Ensure    = 'Present'
      }
      #Get Office Online Server installation files
      File APPLICATION_OOSGetSources {
        SourcePath      = $oosPaths.Source
        DestinationPath = $oosPaths.Destination
        Ensure          = 'Present'
        Recurse         = $true
        Credential      = $SETUP
        MatchSource     = $true
      }
      Log APPLICATION_OOSGetSources_Completed {
        #The message below gets written to the Microsoft-Windows-Desired State Configuration/Analytic log
        Message   = 'Finished running the file resource with ID APPLICATION_WACGetSources'
        DependsOn = '[File]APPLICATION_OOSGetSources'
      }
      #Install Office Online Server
      OfficeOnlineServerInstall APPLICATION_OOSInstallBinaries {
        Path      = (Join-NodePath $oosPaths.Binaries 'setup.exe')
        DependsOn = $prereqDependencies, '[File]APPLICATION_OOSGetSources'
        Ensure    = 'Present'
      }
      #Install Office Online Server Language Pack fr-FR
      OfficeOnlineServerInstallLanguagePack APPLICATION_OOSInstallLP {
        BinaryDir = (Join-NodePath $oosPaths.LanguagePack 'Fr-fr')
        Language  = 'fr-fr'
        DependsOn = $prereqDependencies, '[File]APPLICATION_OOSGetSources', '[OfficeOnlineServerInstall]APPLICATION_OOSInstallBinaries'
        Ensure    = 'Present'
      }
      #Install Office Online Server Updates.
      # CUFileName may be a filename (resolved under $oosPaths.CumulativeUpdate, the original
      # behaviour) or a fully-qualified path (used as-is). IsPathRooted preserves backward
      # compatibility for existing .psd1 files.
      if ($null -ne $ConfigurationData.NonNodeData.OOS.CUFileName) {
        $oosCuValue = $ConfigurationData.NonNodeData.OOS.CUFileName
        $oosCuSetupFile = if ([System.IO.Path]::IsPathRooted($oosCuValue)) {
          $oosCuValue
        }
        else {
          Join-NodePath $oosPaths.CumulativeUpdate $oosCuValue
        }
        OfficeOnlineServerProductUpdate APPLICATION_OOSInstallCU {
          Ensure               = 'Present'
          DependsOn            = '[OfficeOnlineServerInstallLanguagePack]APPLICATION_OOSInstallLP'
          PsDscRunAsCredential = $SETUP
          SetupFile            = $oosCuSetupFile
          Servers              = $ConfigurationData.NonNodeData.OOS.AllServers
        }
      }
      #Import Certificate to LocalMachine\My store
      $oosCertificate = $ConfigurationData.NonNodeData.ADC.certificates | Where-Object -FilterScript { $_.Name -eq 'OfficeOnlineCert' }
      #Retrieve the certificate Thumprint from CertPath
      try {
        $getOOSCertificate = Get-CertThumbprint -CertPath "$($oosCertificate.CertPath)"
      }
      catch {
        Write-Error "Failed to retrieve the certificate: $_"
        throw
      }
      PfxImport APPLICATION_OOSCertificateImport {
        DependsOn  = '[OfficeOnlineServerProductUpdate]APPLICATION_OOSInstallCU'
        Thumbprint = $getOOSCertificate.Thumbprint
        Path       = "$($oosCertificate.PfxPath)"
        Store      = 'My'
        Location   = 'LocalMachine'
        # Per-cert PFX password: resolves the PSCredential auto-materialised by the secrets loader
        # in Secrets.psd1 (Name = $oosCertificate.Name, i.e. 'OfficeOnlineCert').
        Credential = (Get-Variable -Name $oosCertificate.Name -ValueOnly)
        Exportable = $true
        Ensure     = 'Present'
      }
      #Create Office Online Server Farm or Join the Farm
      if ($Node.IsMaster) {
        #Creation de la ferme WAC
        OfficeOnlineServerFarm APPLICATION_CreateWACFarm {
          DependsOn                   = '[PfxImport]APPLICATION_OOSCertificateImport'
          InternalURL                 = "http://$($ConfigurationData.NonNodeData.OOS.URL)"
          ExternalURL                 = "https://$($ConfigurationData.NonNodeData.OOS.URL)"
          EditingEnabled              = $true
          CertificateName             = "$($oosCertificate.FriendlyName)"
          LogLocation                 = "$($ConfigurationData.NonNodeData.Drives.Logs)\$($ConfigurationData.NonNodeData.OOS.LogLocation)"
          CacheLocation               = "$($ConfigurationData.NonNodeData.Drives.Logs)\$($ConfigurationData.NonNodeData.OOS.CacheLocation)"
          RenderingLocalCacheLocation = "$($ConfigurationData.NonNodeData.Drives.Logs)\$($ConfigurationData.NonNodeData.OOS.RenderingLocalCacheLocation)"
          SSLOffloaded                = $false
          AllowHttp                   = $True
        }
      }
      else {
        #Join existing Office Online Server farm.
        # NOTE: the OOS Node block is gated on IsOOSServer (not IsWACServer); look up the master accordingly.
        $MachineToJoin = $AllNodes.Where{ $_.IsOOSServer -and $_.IsMaster }.Nodename
        OfficeOnlineServerMachine APPLICATION_JoinWACFarm {
          DependsOn     = '[PfxImport]APPLICATION_OOSCertificateImport'
          Ensure        = 'Present'
          MachineToJoin = $MachineToJoin
        }
      }
    }
  }
  #Run the CfgAppSps configuration with the provided ConfigurationData
  # Note: Import-PowerShellDataFile returns hashtables, so use ForEach-Object
  # (hashtable dot-syntax) instead of Select-Object -ExpandProperty.
  $nodeList = ($configurationData.AllNodes | Where-Object { $_.NodeName -ne '*' } | ForEach-Object { $_.NodeName }) -join ', '
  Write-Host ("[{0}] Compiling CfgAppSps for node(s) : {1}" -f (Get-Date -Format 'o'), $nodeList)
  Write-Host ("[{0}] MOF output path            : {1}" -f (Get-Date -Format 'o'), $mofOutputPath)
  CfgAppSps -ConfigurationData $ConfigurationData -OutputPath $mofOutputPath

  #Checksum the generated MOF files
  New-DscChecksum -Force -Path $mofOutputPath -Verbose
  Write-Host ("[{0}] Compilation complete." -f (Get-Date -Format 'o'))
}
catch {
  # Preserve full error context (script, line number, exception message) before rethrowing.
  Write-Error -Message ("CfgAppSps compilation failed at {0}:{1} - {2}" -f $_.InvocationInfo.ScriptName, $_.InvocationInfo.ScriptLineNumber, $_.Exception.Message) -ErrorAction Continue
  throw
}
