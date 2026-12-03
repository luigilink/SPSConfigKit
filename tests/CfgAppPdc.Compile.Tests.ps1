<#
.SYNOPSIS
  Compiles scripts/pdc/CfgAppPdc.ps1 with dummy secrets and certificates and asserts on the MOF.

.NOTES
  Skipped outside an elevated Windows PowerShell 5.1 with the DSC modules installed.
  Details: wiki/Release-Process.md ("The compilation tests").
#>

BeforeDiscovery {
  . (Join-Path $PSScriptRoot 'CompileTestHelpers.ps1')
  $skipCompile = Get-CompileSkipReason -ScriptPath (Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/pdc/CfgAppPdc.ps1')
  if ($skipCompile) { Write-Warning "Skipping CfgAppPdc compilation tests: $skipCompile" }

  # Invalid web application settings: each must stop the compilation with a message naming the setting (the
  # edits of the psd1 are defined at run time under the same Id).
  $invalidConfigurations = @(
    @{ Id = 'webapp-auth-invalid'; Title = 'an unknown web application authentication'; Message = "*WebApplications 'SharePoint': Authentication 'Negotiate' is invalid*NTLM, Kerberos*" }
    @{ Id = 'webapp-duplicate-spn'; Title = 'two Kerberos web applications on the same host name'; Message = "*Duplicate SPN 'HTTP/sharepoint' in NonNodeData.WebApplications*SharePointBis*SharePoint*" }
    @{ Id = 'webapp-no-a-record'; Title = 'a Kerberos host name without an A record in DnsRecords'; Message = "*no A record named 'portal'*CNAME*" }
    @{ Id = 'webapp-host-domain'; Title = 'a Kerberos host name outside the domain'; Message = "*HostName 'sharepoint.fabrikam.com' must be '<host>.contoso.com'*" }
  )
}

# Nothing runs outside this Describe, so a skipped run never creates certificates or files.
Describe 'CfgAppPdc compilation' -Tag 'Compile' -Skip:($null -ne $skipCompile) {

  BeforeAll {
    . (Join-Path $PSScriptRoot 'CompileTestHelpers.ps1')
    $script:ConfigScript = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/pdc/CfgAppPdc.ps1'
    $script:ConfigData = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/pdc/CfgAppPdc.psd1'
    $script:CertificateNames = 'DscPullCert', 'SharePointCert', 'SharePointAdminCert', 'SharePointWorkflowCert', 'OfficeOnlineCert', 'SQLServerCert'
    $script:Env = New-CompileTestEnvironment -Account (@(
        @{ Name = 'ADSETUP'; UserName = 'CONTOSO\svcadsetup'; IsAdAccount = $false }
        @{ Name = 'ADSAFEMODE'; UserName = 'DSRM'; IsAdAccount = $false }
        @{ Name = 'SQLSERVER'; UserName = 'CONTOSO\svcsqlserver' }
        @{ Name = 'ADSYNC'; UserName = 'CONTOSO\svcspsadsync' }
        @{ Name = 'IISAPP'; UserName = 'CONTOSO\svcspsiisapp' }
      ) + @($script:CertificateNames | ForEach-Object { @{ Name = $_; UserName = $_; IsAdAccount = $false } })) -User @(
      @{ Name = 'Giulia Romano'; UserName = 'CONTOSO\giulia.romano'; DisplayName = 'Giulia Romano'; GivenName = 'Giulia'; SurName = 'Romano' }
    )

    function Invoke-PdcCompile {
      param([string] $Name, [bool] $EdgePolicies, [bool] $CertificateAuthority, [string] $PendingReboot = '', [scriptblock] $Edit)
      $transform = {
        param([string] $Text, [bool] $EdgePolicies, [bool] $CertificateAuthority, [string] $PendingReboot, [scriptblock] $Edit)
        if (-not $EdgePolicies) {
          $Text = Edit-Text $Text '(?m)^([ \t]*ApplyEdgePolicies[ \t]*=[ \t]*)\$True' '{G1}$False'
        }
        if (-not $CertificateAuthority) {
          $Text = Edit-Text $Text '(?m)^([ \t]*IsADCServer[ \t]*=[ \t]*)\$True' '{G1}$False'
        }
        # PendingReboot: Invert flips both shipped values; the Omit* modes remove the block or one key
        # (the other key, when kept, is flipped so a regression of the fallback shows).
        $fileRenameLine = '(?m)^[ \t]*SkipPendingFileRename[ \t]*=[ \t]*\$true[ \t]*\r?\n'
        $windowsUpdateLine = '(?m)^[ \t]*SkipWindowsUpdate[ \t]*=[ \t]*\$false[ \t]*\r?\n'
        $fileRenameFlip = '(?m)^([ \t]*SkipPendingFileRename[ \t]*=[ \t]*)\$true'
        $windowsUpdateFlip = '(?m)^([ \t]*SkipWindowsUpdate[ \t]*=[ \t]*)\$false'
        switch ($PendingReboot) {
          'Invert' {
            $Text = Edit-Text $Text $fileRenameFlip '{G1}$false'
            $Text = Edit-Text $Text $windowsUpdateFlip '{G1}$true'
          }
          'OmitBlock' { $Text = Edit-Text $Text '(?ms)^[ \t]*PendingReboot[ \t]*=[ \t]*@\{.*?^[ \t]*\}[ \t]*\r?\n' '' }
          'OmitFileRename' {
            $Text = Edit-Text $Text $fileRenameLine ''
            $Text = Edit-Text $Text $windowsUpdateFlip '{G1}$true'
          }
          'OmitWindowsUpdate' {
            $Text = Edit-Text $Text $windowsUpdateLine ''
            $Text = Edit-Text $Text $fileRenameFlip '{G1}$false'
          }
        }
        # Any further change of the psd1 text (the web application variants).
        if ($Edit) { $Text = & $Edit $Text }
        return $Text
      }
      $configFile = New-CompileConfigFile -Environment $script:Env -ConfigPath $script:ConfigData -Name $Name `
        -Transform $transform -TransformArgument @{ EdgePolicies = $EdgePolicies; CertificateAuthority = $CertificateAuthority; PendingReboot = $PendingReboot; Edit = $Edit }
      return Invoke-CompileConfiguration -Environment $script:Env -ScriptPath $script:ConfigScript -ConfigFile $configFile -Name $Name
    }

    # Compiles an invalid variant: whether it threw, the message, and the node MOFs left behind.
    function Invoke-PdcFailure {
      param([string] $Name, [scriptblock] $Edit)
      $result = @{ Threw = $false }
      # DSC may report the real message as a non-terminating error before its generic terminating one.
      $messages = New-Object System.Collections.Generic.List[string]
      try {
        Invoke-PdcCompile -Name $Name -EdgePolicies $true -CertificateAuthority $true -Edit $Edit 2>&1 |
          ForEach-Object { if ($_ -is [System.Management.Automation.ErrorRecord]) { $messages.Add($_.Exception.Message) } }
      }
      catch { $result.Threw = $true; $messages.Add($_.Exception.Message) }
      $result.Message = $messages -join "`n"
      $result.MofCount = @(Get-ChildItem -Path (Join-Path $script:Env.Work ('MOF-' + $Name)) -Filter '*.mof' -ErrorAction SilentlyContinue).Count
      return [pscustomobject]$result
    }

    # Edits of the shipped web application entry of NonNodeData.WebApplications (Authentication = 'NTLM').
    $script:KerberosEdit = { param([string] $Text) Edit-Text $Text "(?m)^([ \t]*@\{[^\r\n]*Authentication[ \t]*=[ \t]*)'NTLM'" "{G1}'Kerberos'" }
    $script:InvalidWebAppEdits = @{
      'webapp-auth-invalid'  = { param([string] $Text) Edit-Text $Text "(?m)^([ \t]*@\{[^\r\n]*Authentication[ \t]*=[ \t]*)'NTLM'" "{G1}'Negotiate'" }
      'webapp-duplicate-spn' = {
        param([string] $Text)
        # A second Kerberos web application on the same host name (another case) is declared before the shipped one.
        $Text = & $script:KerberosEdit $Text
        Edit-Text $Text "(?m)^([ \t]*)(?=@\{[^\r\n]*Authentication[ \t]*=)" "{G1}@{ Name = 'SharePointBis'; HostName = 'SharePoint.contoso.com'; Authentication = 'Kerberos' }`n{G1}"
      }
      'webapp-no-a-record'   = {
        param([string] $Text)
        Edit-Text (& $script:KerberosEdit $Text) "(?m)^([ \t]*@\{[^\r\n]*HostName[ \t]*=[ \t]*)'sharepoint\.contoso\.com'" "{G1}'portal.contoso.com'"
      }
      'webapp-host-domain'   = {
        param([string] $Text)
        Edit-Text (& $script:KerberosEdit $Text) "(?m)^([ \t]*@\{[^\r\n]*HostName[ \t]*=[ \t]*)'sharepoint\.contoso\.com'" "{G1}'sharepoint.fabrikam.com'"
      }
    }

    # MOF text of a resource with the escaped backslashes decoded.
    function Get-DecodedBlock {
      param($Resource, [string] $Id)
      return (($Resource | Where-Object { $_.Id -eq $Id }).Text -replace '\\\\', '\')
    }
  }

  AfterAll {
    Remove-CompileTestEnvironment -Environment $script:Env
  }

  Context 'shipped defaults (Edge policies and certificate authority enabled)' {
    BeforeAll {
      $script:MofFolder = Invoke-PdcCompile -Name 'default' -EdgePolicies $true -CertificateAuthority $true
      $script:MofFile = Join-Path $script:MofFolder 'PDC1.mof'
      $script:Resources = @(Get-MofResource -Path $script:MofFile)
      $script:Ids = @($script:Resources | ForEach-Object { $_.Id })
      $script:DependsOn = @{}
      foreach ($resource in $script:Resources) { $script:DependsOn[$resource.Id] = $resource.DependsOn }
    }

    It 'generates a MOF and a checksum for the PDC1 node' {
      Test-Path -LiteralPath $script:MofFile | Should -BeTrue
      Test-Path -LiteralPath ($script:MofFile + '.checksum') | Should -BeTrue
    }

    It 'contains <_>' -ForEach @(
      '[File]APPLICATION_SpsAddSoftwarePackages'
      '[Service]SYSTEM_SvcSpoolerManualStopped'
      '[Service]SYSTEM_SvcAudioSrvManualStopped'
      '[Service]SYSTEM_SvcTWerSvcDisableStopped'
      '[Script]SYSTEM_FirewallBuiltInRulesCheck'
      '[Firewall]SYSTEM_FileAndPrinterSharing_FPS-SMB-In-TCP'
      '[Firewall]SYSTEM_RemoteEventLogManagement_RemoteEventLogSvc-In-TCP'
      '[WindowsFeature]SYSTEM_ADS_Feature_RSAT-AD-Tools'
      '[Script]SYSTEM_DnsServerAddress_SetDNS'
      '[WindowsFeature]SYSTEM_ADS_Feature_AD-Domain-Services'
      '[WindowsFeature]SYSTEM_ADS_Feature_DNS'
      '[WindowsFeature]SYSTEM_ADS_Feature_RSAT-DNS-Server'
      '[ADDomain]SYSTEM_ADS_CreateADForest'
      '[PendingReboot]RebootOnSignalFromCreateADForest'
      '[WaitForADDomain]WaitForDCReady'
      '[Script]ConfigureEdgePolicies'
      '[ADOrganizationalUnit]SYSTEM_ADS_CreateServiceAccount_OU'
      '[ADOrganizationalUnit]SYSTEM_ADS_CreateINT_OU'
      '[DnsRecordA]SYSTEM_ADS_DnsRecord_sharepoint'
      '[DnsRecordA]SYSTEM_ADS_DnsRecord_sharepoint-admin'
      '[DnsRecordA]SYSTEM_ADS_DnsRecord_sharepoint-workflow'
      '[DnsRecordA]SYSTEM_ADS_DnsRecord_oosweb'
      '[ADUser]SYSTEM_ADS_CreateServiceAccount_SQLSERVER'
      '[ADUser]SYSTEM_ADS_CreateServiceAccount_ADSYNC'
      '[ADUser]SYSTEM_ADS_CreateServiceAccount_IISAPP'
      '[ADObjectPermissionEntry]SYSTEM_ADS_GrantADSyncReplicateDirectoryChanges'
      '[ADUser]SYSTEM_ADS_CreateUserAccount_Giulia Romano'
      '[WindowsFeature]SYSTEM_ADS_Feature_ADCS-Cert-Authority'
      '[ADCSCertificationAuthority]SYSTEM_ADS_CreateADCertificateAuthority'
      '[WaitForCertificateServices]WaitAfterADCSProvisioning'
      '[WindowsFeature]SYSTEM_ADS_Feature_ADCS-ManagementTools'
    ) {
      $script:Ids | Should -Contain $_
    }

    It 'requests, exports (.cer and .pfx) every configured certificate: <_>' -ForEach @(
      'DscPullCert', 'SharePointCert', 'SharePointAdminCert', 'SharePointWorkflowCert', 'OfficeOnlineCert', 'SQLServerCert'
    ) {
      $script:Ids | Should -Contain "[Certreq]SYSTEM_ADS_CreateCertificate$_"
      $script:Ids | Should -Contain "[CertificateExport]SYSTEM_ADS_ExportCER_$_"
      $script:Ids | Should -Contain "[CertificateExport]SYSTEM_ADS_ExportPFX_$_"
    }

    It 'registers no SPN with the shipped web application authentication (NTLM)' {
      @($script:Ids | Where-Object { $_ -match '^\[ADServicePrincipalName\]' }).Count | Should -Be 0
    }

    It 'does not provision the credential containers as AD users' {
      foreach ($name in @('ADSETUP', 'ADSAFEMODE') + $script:CertificateNames) {
        $script:Ids | Should -Not -Contain "[ADUser]SYSTEM_ADS_CreateServiceAccount_$name"
      }
    }

    It 'builds the forest, then waits for the domain controller before everything that needs the domain' {
      $script:DependsOn['[ADDomain]SYSTEM_ADS_CreateADForest'] | Should -Contain '[WindowsFeature]SYSTEM_ADS_Feature_DNS'
      $script:DependsOn['[PendingReboot]RebootOnSignalFromCreateADForest'] | Should -Contain '[ADDomain]SYSTEM_ADS_CreateADForest'
      $script:DependsOn['[WaitForADDomain]WaitForDCReady'] | Should -Contain '[PendingReboot]RebootOnSignalFromCreateADForest'
      foreach ($id in '[ADOrganizationalUnit]SYSTEM_ADS_CreateServiceAccount_OU', '[ADOrganizationalUnit]SYSTEM_ADS_CreateINT_OU',
        '[DnsRecordA]SYSTEM_ADS_DnsRecord_oosweb', '[Script]ConfigureEdgePolicies', '[WindowsFeature]SYSTEM_ADS_Feature_ADCS-Cert-Authority') {
        $script:DependsOn[$id] | Should -Contain '[WaitForADDomain]WaitForDCReady' -Because "$id needs the domain"
      }
    }

    It 'creates the accounts in their organizational unit and grants the AD sync right after the account' {
      $script:DependsOn['[ADUser]SYSTEM_ADS_CreateServiceAccount_SQLSERVER'] | Should -Contain '[ADOrganizationalUnit]SYSTEM_ADS_CreateServiceAccount_OU'
      $script:DependsOn['[ADUser]SYSTEM_ADS_CreateUserAccount_Giulia Romano'] | Should -Contain '[ADOrganizationalUnit]SYSTEM_ADS_CreateINT_OU'
      $script:DependsOn['[ADObjectPermissionEntry]SYSTEM_ADS_GrantADSyncReplicateDirectoryChanges'] | Should -Contain '[ADUser]SYSTEM_ADS_CreateServiceAccount_ADSYNC'
    }

    It 'chains the certificate authority, its readiness check and the certificate requests' {
      $script:DependsOn['[ADCSCertificationAuthority]SYSTEM_ADS_CreateADCertificateAuthority'] | Should -Contain '[WindowsFeature]SYSTEM_ADS_Feature_ADCS-Cert-Authority'
      $script:DependsOn['[WaitForCertificateServices]WaitAfterADCSProvisioning'] | Should -Contain '[ADCSCertificationAuthority]SYSTEM_ADS_CreateADCertificateAuthority'
      $script:DependsOn['[Certreq]SYSTEM_ADS_CreateCertificateDscPullCert'] | Should -Contain '[WaitForCertificateServices]WaitAfterADCSProvisioning'
      $script:DependsOn['[CertificateExport]SYSTEM_ADS_ExportCER_DscPullCert'] | Should -Contain '[Certreq]SYSTEM_ADS_CreateCertificateDscPullCert'
      $script:DependsOn['[CertificateExport]SYSTEM_ADS_ExportPFX_DscPullCert'] | Should -Contain '[Certreq]SYSTEM_ADS_CreateCertificateDscPullCert'
    }

    It 'has no DependsOn pointing to a resource missing from the MOF' {
      $dangling = @(Get-DanglingDependsOn -Resource $script:Resources)
      $dangling.Count | Should -Be 0 -Because ('dangling DependsOn: ' + ($dangling -join ', '))
    }

    It 'makes the reboot check ignore PendingFileRenameOperations and honour Windows Update by default (#88, #101)' {
      $block = Get-DecodedBlock -Resource $script:Resources -Id '[PendingReboot]RebootOnSignalFromCreateADForest'
      $block | Should -Match 'SkipPendingFileRename\s*=\s*True'
      $block | Should -Match 'SkipWindowsUpdate\s*=\s*False'
    }

    It 'derives the exported certificate paths from the share root' {
      $cer = Get-DecodedBlock -Resource $script:Resources -Id '[CertificateExport]SYSTEM_ADS_ExportCER_DscPullCert'
      $pfx = Get-DecodedBlock -Resource $script:Resources -Id '[CertificateExport]SYSTEM_ADS_ExportPFX_DscPullCert'
      $cer.Contains('Path = "' + $script:Env.Share + '\DscPull.cer"') | Should -BeTrue
      $pfx.Contains('Path = "' + $script:Env.Share + '\DscPull.pfx"') | Should -BeTrue
    }

    It 'publishes the DNS records of the configuration with the configured address' {
      $block = Get-DecodedBlock -Resource $script:Resources -Id '[DnsRecordA]SYSTEM_ADS_DnsRecord_sharepoint-workflow'
      $block | Should -Match 'ZoneName\s*=\s*"contoso\.com"'
      $block | Should -Match 'Name\s*=\s*"sharepoint-workflow"'
      $block | Should -Match 'IPv4Address\s*=\s*"10\.1\.1\.41"'
    }

    It 'exports every PFX with the encrypted password of its own certificate secret: <_>' -ForEach @(
      'DscPullCert', 'SharePointCert', 'SharePointAdminCert', 'SharePointWorkflowCert', 'OfficeOnlineCert', 'SQLServerCert'
    ) {
      $certificate = $_
      $text = Get-Content -LiteralPath $script:MofFile -Raw
      $block = ($script:Resources | Where-Object { $_.Id -eq "[CertificateExport]SYSTEM_ADS_ExportPFX_$certificate" }).Text
      $reference = [regex]::Match($block, 'Password\s*=\s*\$(?<alias>MSFT_Credential\w+)')
      $reference.Success | Should -BeTrue -Because 'the PFX export must reference a credential for its password'
      $alias = [regex]::Escape($reference.Groups['alias'].Value)
      $instance = [regex]::Match($text, '(?s)instance of MSFT_Credential as \$' + $alias + '\s*\{(?<body>.*?)\};').Groups['body'].Value
      $instance | Should -Match ('UserName\s*=\s*"' + $certificate + '"')
      $instance | Should -Match 'Password\s*=\s*"-----BEGIN CMS-----'
    }

    It 'creates the Edge policy GPO from the configured policies' {
      $block = Get-DecodedBlock -Resource $script:Resources -Id '[Script]ConfigureEdgePolicies'
      $block | Should -Match 'Edge_browser'
      $block | Should -Match 'AuthServerAllowlist'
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

  Context 'PendingReboot sources in NonNodeData.ADS.PendingReboot' {
    BeforeAll {
      function Get-PendingRebootBlock {
        param([string] $Mode)
        $mofFolder = Invoke-PdcCompile -Name ('pendingreboot-' + $Mode) -EdgePolicies $true -CertificateAuthority $true -PendingReboot $Mode
        $resources = @(Get-MofResource -Path (Join-Path $mofFolder 'PDC1.mof'))
        return Get-DecodedBlock -Resource $resources -Id '[PendingReboot]RebootOnSignalFromCreateADForest'
      }
    }

    It 'passes the configured values to the PendingReboot resource' {
      $block = Get-PendingRebootBlock -Mode 'Invert'
      $block | Should -Match 'SkipPendingFileRename\s*=\s*False'
      $block | Should -Match 'SkipWindowsUpdate\s*=\s*True'
    }

    It 'falls back to the defaults when the whole block is omitted (an existing psd1)' {
      $block = Get-PendingRebootBlock -Mode 'OmitBlock'
      $block | Should -Match 'SkipPendingFileRename\s*=\s*True'
      $block | Should -Match 'SkipWindowsUpdate\s*=\s*False'
    }

    It 'falls back to the default of SkipPendingFileRename and keeps the supplied SkipWindowsUpdate' {
      $block = Get-PendingRebootBlock -Mode 'OmitFileRename'
      $block | Should -Match 'SkipPendingFileRename\s*=\s*True'
      $block | Should -Match 'SkipWindowsUpdate\s*=\s*True'
    }

    It 'falls back to the default of SkipWindowsUpdate and keeps the supplied SkipPendingFileRename' {
      $block = Get-PendingRebootBlock -Mode 'OmitWindowsUpdate'
      $block | Should -Match 'SkipPendingFileRename\s*=\s*False'
      $block | Should -Match 'SkipWindowsUpdate\s*=\s*False'
    }
  }

  Context 'Kerberos web application (#138)' {
    BeforeAll {
      $mofFolder = Invoke-PdcCompile -Name 'kerberos' -EdgePolicies $true -CertificateAuthority $true -Edit $script:KerberosEdit
      $script:Resources = @(Get-MofResource -Path (Join-Path $mofFolder 'PDC1.mof'))
      $script:Ids = @($script:Resources | ForEach-Object { $_.Id })
    }

    It 'registers <Spn> on the IISAPP account after the account is created' -ForEach @(
      @{ Spn = 'HTTP/sharepoint'; Id = '[ADServicePrincipalName]SYSTEM_ADS_ServicePrincipalName_HTTP_sharepoint' }
      @{ Spn = 'HTTP/sharepoint.contoso.com'; Id = '[ADServicePrincipalName]SYSTEM_ADS_ServicePrincipalName_HTTP_sharepoint_contoso_com' }
    ) {
      $script:Ids | Should -Contain $Id
      $block = Get-DecodedBlock -Resource $script:Resources -Id $Id
      Get-MofValue -Block $block -Name 'ServicePrincipalName' | Should -Be $Spn
      Get-MofValue -Block $block -Name 'Account' | Should -Be 'svcspsiisapp'
      Get-MofValue -Block $block -Name 'Ensure' | Should -Be 'Present'
      ($script:Resources | Where-Object { $_.Id -eq $Id }).DependsOn | Should -Contain '[ADUser]SYSTEM_ADS_CreateServiceAccount_IISAPP'
    }

    It 'registers no other SPN' {
      @($script:Ids | Where-Object { $_ -match '^\[ADServicePrincipalName\]' }).Count | Should -Be 2
    }

    It 'still publishes the A record of the host name' {
      $script:Ids | Should -Contain '[DnsRecordA]SYSTEM_ADS_DnsRecord_sharepoint'
    }

    It 'has no DependsOn pointing to a resource missing from the MOF' {
      $dangling = @(Get-DanglingDependsOn -Resource $script:Resources)
      $dangling.Count | Should -Be 0 -Because ('dangling DependsOn: ' + ($dangling -join ', '))
    }
  }

  Context 'invalid web application settings stop the compilation' {
    It 'fails on <Title> and names the setting, without leaving a node MOF' -ForEach $invalidConfigurations {
      $script:InvalidWebAppEdits.ContainsKey($Id) | Should -BeTrue -Because "the edit of '$Id' is missing"
      $result = Invoke-PdcFailure -Name ('invalid-' + $Id) -Edit $script:InvalidWebAppEdits[$Id]
      $result.Threw | Should -BeTrue -Because 'the compilation must not succeed'
      $result.Message | Should -BeLike $Message
      $result.MofCount | Should -Be 0 -Because 'a failed compilation must not leave a node MOF to publish'
    }
  }

  Context 'ApplyEdgePolicies disabled' {
    BeforeAll {
      $mofFolder = Invoke-PdcCompile -Name 'noedge' -EdgePolicies $false -CertificateAuthority $true
      $script:Resources = @(Get-MofResource -Path (Join-Path $mofFolder 'PDC1.mof'))
      $script:Ids = @($script:Resources | ForEach-Object { $_.Id })
    }

    It 'does not create the Edge policy GPO' {
      $script:Ids | Should -Not -Contain '[Script]ConfigureEdgePolicies'
    }

    It 'still provisions the organizational units and the accounts' {
      $script:Ids | Should -Contain '[ADOrganizationalUnit]SYSTEM_ADS_CreateServiceAccount_OU'
      $script:Ids | Should -Contain '[ADOrganizationalUnit]SYSTEM_ADS_CreateINT_OU'
      $script:Ids | Should -Contain '[ADUser]SYSTEM_ADS_CreateServiceAccount_SQLSERVER'
      $script:Ids | Should -Contain '[ADUser]SYSTEM_ADS_CreateUserAccount_Giulia Romano'
    }

    It 'has no DependsOn pointing to a resource missing from the MOF' {
      $dangling = @(Get-DanglingDependsOn -Resource $script:Resources)
      $dangling.Count | Should -Be 0 -Because ('dangling DependsOn: ' + ($dangling -join ', '))
    }
  }

  Context 'certificate authority disabled' {
    BeforeAll {
      $mofFolder = Invoke-PdcCompile -Name 'noca' -EdgePolicies $true -CertificateAuthority $false
      $script:Resources = @(Get-MofResource -Path (Join-Path $mofFolder 'PDC1.mof'))
      $script:Ids = @($script:Resources | ForEach-Object { $_.Id })
    }

    It 'does not contain any certificate authority or certificate resource' {
      @($script:Ids | Where-Object { $_ -match 'ADCS|Certreq|CertificateExport|WaitForCertificateServices' }).Count | Should -Be 0
    }

    It 'still builds the domain' {
      $script:Ids | Should -Contain '[ADDomain]SYSTEM_ADS_CreateADForest'
      $script:Ids | Should -Contain '[WaitForADDomain]WaitForDCReady'
    }

    It 'has no DependsOn pointing to a resource missing from the MOF' {
      $dangling = @(Get-DanglingDependsOn -Resource $script:Resources)
      $dangling.Count | Should -Be 0 -Because ('dangling DependsOn: ' + ($dangling -join ', '))
    }
  }
}
