<#
.SYNOPSIS
  Pester tests for the scripts of scripts/init that can run on an elevated Windows PowerShell 5.1.

.DESCRIPTION
  Initialize-DscEncryption.ps1 is run for real, in a throw-away copy of the scripts folder: it creates
  a self-signed certificate (unique subject, removed at the end) in Cert:\LocalMachine\My, exports it to a
  temporary folder and patches the temporary copies of the Cfg*.psd1. The shipped files are never touched.

  The other scripts are only run up to their first checks (missing manifest, missing configuration,
  nothing to do, unknown disk with -WhatIf), which stop before they change anything.

  Everything is skipped outside an elevated Windows PowerShell 5.1 session, except on GitHub Actions
  where a Windows PowerShell 5.1 session that is not elevated fails, so the suite cannot be skipped
  silently by a change of runner.

.NOTES
  Requires Pester 5.3 or later.
#>

#Requires -Version 5.1
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.3.0' }

BeforeDiscovery {
  $isDesktop = $PSVersionTable.PSEdition -ne 'Core'
  $isElevated = $false
  if ($isDesktop) {
    try {
      $isElevated = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    }
    catch { $isElevated = $false }
  }
  $skipWindows = (-not $isDesktop) -or ((-not $isElevated) -and ($env:GITHUB_ACTIONS -ne 'true'))
}

Describe 'scripts/init on an elevated Windows PowerShell 5.1 session' -Tag 'Windows' -Skip:$skipWindows {

  BeforeAll {
    $isAdministrator = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if (-not $isAdministrator) { throw 'These tests need an elevated Windows PowerShell 5.1 session.' }

    $script:RepoRoot = Split-Path -Parent $PSScriptRoot
    $script:InitRoot = Join-Path $script:RepoRoot 'scripts/init'
    $script:Work = Join-Path ([System.IO.Path]::GetTempPath()) ('SPSInitTests-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Path $script:Work -Force | Out-Null
    $script:Subject = 'SPSConfigKit CI Encryption ' + [guid]::NewGuid().ToString('N').Substring(0, 8)
    $script:PfxSecret = ConvertTo-SecureString -String ([guid]::NewGuid().ToString('N') + 'aA1!') -AsPlainText -Force

    # The scripts clear the console, which a CI host does not have.
    function Clear-Host { }

    function Get-Hash {
      param([string] $Path)
      (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
    }

    # A copy of scripts/init/Initialize-DscEncryption.ps1 and of every Cfg*.psd1, in the same layout, so the
    # script patches the copies (it patches every Cfg*.psd1 under the parent folder of its own folder).
    function New-Stage {
      param([string] $Name)
      $root = Join-Path $script:Work $Name
      $initFolder = Join-Path $root 'scripts/init'
      New-Item -ItemType Directory -Path $initFolder -Force | Out-Null
      Copy-Item -LiteralPath (Join-Path $script:InitRoot 'Initialize-DscEncryption.ps1') -Destination $initFolder
      $copies = @()
      foreach ($file in Get-ChildItem -LiteralPath (Join-Path $script:RepoRoot 'scripts') -Recurse -Filter 'Cfg*.psd1' -File) {
        $relative = $file.FullName.Substring((Join-Path $script:RepoRoot 'scripts').Length).TrimStart('\', '/')
        $target = Join-Path (Join-Path $root 'scripts') $relative
        New-Item -ItemType Directory -Path (Split-Path -Parent $target) -Force | Out-Null
        Copy-Item -LiteralPath $file.FullName -Destination $target
        $data = Import-PowerShellDataFile -LiteralPath $file.FullName
        $hasNodes = $data.ContainsKey('AllNodes') -and (@($data.AllNodes | Where-Object { $null -ne $_ }).Count -gt 0)
        $copies += [pscustomobject]@{ Path = $target; Original = $file.FullName; OriginalHash = (Get-Hash $file.FullName); HasNodes = $hasNodes }
      }
      $share = Join-Path $root 'share'
      New-Item -ItemType Directory -Path $share -Force | Out-Null
      [pscustomobject]@{ Script = (Join-Path $initFolder 'Initialize-DscEncryption.ps1'); Share = $share; Psd1 = $copies }
    }

    function Invoke-Encryption {
      param($Stage, [hashtable] $Parameter = @{})
      & $Stage.Script -SourcePath $Stage.Share -CertSubject $script:Subject @Parameter *>$null
      [void](Get-DscCertificate)
    }

    # The machine key file of a certificate. Initialize-DscEncryption.ps1 removes the certificate it rotates out
    # without its key, so every certificate is recorded as soon as it is seen and its key file removed in AfterAll.
    $script:SeenKeyFile = New-Object System.Collections.Generic.List[string]
    function Register-KeyFile {
      param($Certificate)
      $name = $null
      try { $name = $Certificate.PrivateKey.CspKeyContainerInfo.UniqueKeyContainerName } catch { $name = $null }
      if (-not $name) {
        try { $name = [System.Security.Cryptography.X509Certificates.RSACertificateExtensions]::GetRSAPrivateKey($Certificate).Key.UniqueName } catch { $name = $null }
      }
      if (-not $name) { return }
      foreach ($folder in 'Microsoft\Crypto\RSA\MachineKeys', 'Microsoft\Crypto\Keys') {
        $path = Join-Path (Join-Path $env:ProgramData $folder) $name
        if ((Test-Path -LiteralPath $path) -and -not $script:SeenKeyFile.Contains($path)) { $script:SeenKeyFile.Add($path) }
      }
    }
    function Get-DscCertificate {
      $certificates = @(Get-ChildItem -Path Cert:\LocalMachine\My | Where-Object { $_.Subject -eq ('CN=' + $script:Subject) })
      foreach ($certificate in $certificates) { Register-KeyFile -Certificate $certificate }
      return $certificates
    }

    function Get-WildcardNode {
      param([string] $Path)
      $data = Import-PowerShellDataFile -LiteralPath $Path
      $wildcard = @($data.AllNodes | Where-Object { $_.NodeName -eq '*' })
      if ($wildcard.Count -ne 1) { throw "Expected one wildcard AllNodes block in $Path" }
      $wildcard[0]
    }

    # The certificate of the first test that needs it, whatever the tests that ran before.
    function Initialize-TestCertificate {
      if ((Get-DscCertificate).Count -eq 0) {
        Invoke-Encryption -Stage (New-Stage -Name ('seed-' + [guid]::NewGuid().ToString('N').Substring(0, 6))) -Parameter @{ NoPatch = $true }
      }
    }

    $script:ShippedHash = @{}
    foreach ($file in Get-ChildItem -LiteralPath $script:InitRoot -Recurse -File) { $script:ShippedHash[$file.FullName] = Get-Hash $file.FullName }
    foreach ($file in Get-ChildItem -LiteralPath (Join-Path $script:RepoRoot 'scripts') -Recurse -Filter 'Cfg*.psd1' -File) { $script:ShippedHash[$file.FullName] = Get-Hash $file.FullName }
  }

  AfterAll {
    # -DeleteKey: removing the certificate alone would leave its private key on the machine.
    if ($script:Subject) {
      foreach ($certificate in @(Get-ChildItem -Path Cert:\LocalMachine\My -ErrorAction SilentlyContinue | Where-Object { $_.Subject -eq ('CN=' + $script:Subject) })) {
        Register-KeyFile -Certificate $certificate
        Remove-Item -LiteralPath ('Cert:\LocalMachine\My\' + $certificate.Thumbprint) -DeleteKey -Force -ErrorAction SilentlyContinue
      }
    }
    # The key of a certificate that the script rotated out of the store (removed without -DeleteKey).
    foreach ($path in $script:SeenKeyFile) { Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue }
    if ($script:Work -and (Test-Path -LiteralPath $script:Work)) {
      Remove-Item -LiteralPath $script:Work -Recurse -Force -ErrorAction SilentlyContinue
    }
  }

  Context 'Initialize-DscEncryption: first run' {
    BeforeAll {
      $script:First = New-Stage -Name 'first'
      Invoke-Encryption -Stage $script:First -Parameter @{ PfxPassword = $script:PfxSecret }
      $script:Certificate = Get-DscCertificate
      $script:CerPath = Join-Path $script:First.Share 'DscEncryption.cer'
      $script:PfxPath = Join-Path $script:First.Share 'DscEncryption.pfx'
    }

    It 'creates one document-encryption certificate with its private key' {
      $script:Certificate.Count | Should -Be 1
      $script:Certificate[0].HasPrivateKey | Should -BeTrue
      @($script:Certificate[0].EnhancedKeyUsageList | Where-Object { $_.ObjectId -eq '1.3.6.1.4.1.311.80.1' }).Count | Should -Be 1
    }

    It 'exports a .cer and a .pfx of the same key pair' {
      $script:CerPath | Should -Exist
      $script:PfxPath | Should -Exist
      (New-Object System.Security.Cryptography.X509Certificates.X509Certificate2 $script:CerPath).Thumbprint | Should -Be $script:Certificate[0].Thumbprint
      (Get-PfxData -FilePath $script:PfxPath -Password $script:PfxSecret).EndEntityCertificates[0].Thumbprint | Should -Be $script:Certificate[0].Thumbprint
    }

    It 'patches the wildcard block of every Cfg*.psd1 copy to encrypt with that certificate' {
      @($script:First.Psd1 | Where-Object { $_.HasNodes }).Count | Should -BeGreaterThan 0
      foreach ($copy in ($script:First.Psd1 | Where-Object { $_.HasNodes })) {
        $wildcard = Get-WildcardNode -Path $copy.Path
        $wildcard.PSDscAllowPlainTextPassword | Should -BeFalse -Because $copy.Path
        $wildcard.CertificateFile | Should -Be $script:CerPath -Because $copy.Path
        $wildcard.Thumbprint | Should -Be $script:Certificate[0].Thumbprint -Because $copy.Path
      }
    }

    It 'keeps every node of the patched files and saves the original once, as .bak' {
      foreach ($copy in ($script:First.Psd1 | Where-Object { $_.HasNodes })) {
        $before = Import-PowerShellDataFile -LiteralPath $copy.Original
        $after = Import-PowerShellDataFile -LiteralPath $copy.Path
        @($after.AllNodes | ForEach-Object { $_.NodeName }) | Should -Be @($before.AllNodes | ForEach-Object { $_.NodeName }) -Because $copy.Path
        ($copy.Path + '.bak') | Should -Exist
        Get-Hash ($copy.Path + '.bak') | Should -Be $copy.OriginalHash -Because $copy.Path
      }
    }

    It 'leaves a Cfg*.psd1 without AllNodes as it is' {
      $others = @($script:First.Psd1 | Where-Object { -not $_.HasNodes })
      $others.Count | Should -BeGreaterThan 0 -Because 'CfgLcmPull.DomainDefaults.sample.psd1 has no AllNodes'
      foreach ($copy in $others) {
        Get-Hash $copy.Path | Should -Be $copy.OriginalHash -Because $copy.Path
        ($copy.Path + '.bak') | Should -Not -Exist
      }
    }

    It 'does not touch the shipped files' {
      foreach ($path in $script:ShippedHash.Keys) {
        Get-Hash $path | Should -Be $script:ShippedHash[$path] -Because $path
      }
    }
  }

  Context 'Initialize-DscEncryption: second run' {
    BeforeAll {
      $script:Second = New-Stage -Name 'second'
      Invoke-Encryption -Stage $script:Second -Parameter @{ PfxPassword = $script:PfxSecret }
      $script:ThumbprintBefore = (Get-DscCertificate)[0].Thumbprint
      $script:HashBefore = @{}
      foreach ($copy in $script:Second.Psd1) { $script:HashBefore[$copy.Path] = Get-Hash $copy.Path }
      Invoke-Encryption -Stage $script:Second -Parameter @{ PfxPassword = $script:PfxSecret }
    }

    It 'reuses the certificate' {
      $certificates = Get-DscCertificate
      $certificates.Count | Should -Be 1
      $certificates[0].Thumbprint | Should -Be $script:ThumbprintBefore
    }

    It 'leaves the patched files unchanged' {
      foreach ($copy in $script:Second.Psd1) {
        Get-Hash $copy.Path | Should -Be $script:HashBefore[$copy.Path] -Because $copy.Path
      }
    }
  }

  Context 'Initialize-DscEncryption: -NoPatch and -Force' {
    It 'leaves the Cfg*.psd1 untouched with -NoPatch' {
      $stage = New-Stage -Name 'nopatch'
      Invoke-Encryption -Stage $stage -Parameter @{ NoPatch = $true }
      foreach ($copy in $stage.Psd1) {
        Get-Hash $copy.Path | Should -Be $copy.OriginalHash -Because $copy.Path
        ($copy.Path + '.bak') | Should -Not -Exist
      }
    }

    It 'refuses -Force without -PfxPassword, before touching the certificate' {
      Initialize-TestCertificate
      $stage = New-Stage -Name 'force-refused'
      $before = (Get-DscCertificate)[0].Thumbprint
      { Invoke-Encryption -Stage $stage -Parameter @{ Force = $true } } | Should -Throw -ExpectedMessage '*-Force rotates*-PfxPassword was not supplied*'
      (Get-DscCertificate)[0].Thumbprint | Should -Be $before
    }

    It 'rotates the certificate with -Force and -PfxPassword and refreshes the thumbprint' {
      $stage = New-Stage -Name 'rotated'
      # Patch the stage with the current certificate first, so the rotation has a thumbprint to replace.
      Invoke-Encryption -Stage $stage -Parameter @{ PfxPassword = $script:PfxSecret }
      $before = (Get-DscCertificate)[0].Thumbprint
      foreach ($copy in ($stage.Psd1 | Where-Object { $_.HasNodes })) {
        (Get-WildcardNode -Path $copy.Path).Thumbprint | Should -Be $before -Because $copy.Path
      }
      Invoke-Encryption -Stage $stage -Parameter @{ Force = $true; PfxPassword = $script:PfxSecret }
      $certificates = Get-DscCertificate
      $certificates.Count | Should -Be 1
      $certificates[0].Thumbprint | Should -Not -Be $before
      foreach ($copy in ($stage.Psd1 | Where-Object { $_.HasNodes })) {
        (Get-WildcardNode -Path $copy.Path).Thumbprint | Should -Be $certificates[0].Thumbprint -Because $copy.Path
        Get-Hash ($copy.Path + '.bak') | Should -Be $copy.OriginalHash -Because 'the backup keeps the original file'
      }
      (New-Object System.Security.Cryptography.X509Certificates.X509Certificate2 (Join-Path $stage.Share 'DscEncryption.cer')).Thumbprint | Should -Be $certificates[0].Thumbprint
      (Get-PfxData -FilePath (Join-Path $stage.Share 'DscEncryption.pfx') -Password $script:PfxSecret).EndEntityCertificates[0].Thumbprint | Should -Be $certificates[0].Thumbprint
    }
  }

  Context 'Initialize-DscDisks, Add-DscNodeToDomain, Initialize-DscNode, Initialize-SoftwarePackages: stop before changing anything' {
    BeforeAll {
      # Initialize-SoftwarePackages.ps1 sets the TLS protocols of the process before it checks its manifest.
      $script:Tls = [Net.ServicePointManager]::SecurityProtocol

      function New-ConfigFile {
        param([string] $Name, [string] $Text)
        $path = Join-Path $script:Work ($Name + '.psd1')
        Set-Content -LiteralPath $path -Value $Text -Encoding UTF8
        $path
      }
    }

    AfterAll {
      [Net.ServicePointManager]::SecurityProtocol = $script:Tls
    }

    It 'Initialize-DscDisks refuses a missing configuration file' {
      { & (Join-Path $script:InitRoot 'Initialize-DscDisks.ps1') -ConfigPath (Join-Path $script:Work 'no-such.psd1') *>$null } |
        Should -Throw -ExpectedMessage 'Missing configuration file*'
    }

    It 'Initialize-DscDisks leaves the storage alone when the customer manages it, or declares no data disk' {
      $managed = New-ConfigFile -Name 'disks-managed' -Text "@{ NonNodeData = @{ ManageDisks = `$false; Disks = @( @{ Id = '98'; Letter = 'F'; Type = 'Data'; FSLabel = 'DATA'; AllocationUnitSize = 4KB } ) } }"
      $osOnly = New-ConfigFile -Name 'disks-os' -Text "@{ NonNodeData = @{ Disks = @( @{ Id = '0'; Letter = 'C'; Type = 'OS'; FSLabel = 'SYSTEM'; AllocationUnitSize = 4KB } ) } }"
      $script = Join-Path $script:InitRoot 'Initialize-DscDisks.ps1'
      (& $script -ConfigPath $managed -WhatIf *>&1 | Out-String) | Should -BeLike '*storage is managed by the customer*'
      (& $script -ConfigPath $osOnly -WhatIf *>&1 | Out-String) | Should -BeLike '*No non-OS disks declared*'
    }

    It 'Initialize-DscDisks reports a disk that does not exist and changes nothing with -WhatIf' {
      $missing = New-ConfigFile -Name 'disks-missing' -Text "@{ NonNodeData = @{ Disks = @( @{ Id = '98'; Letter = 'F'; Type = 'Data'; FSLabel = 'DATA'; AllocationUnitSize = 4KB } ) } }"
      $ErrorActionPreference = 'Continue'
      $output = @()
      $failure = ''
      try {
        & (Join-Path $script:InitRoot 'Initialize-DscDisks.ps1') -ConfigPath $missing -WhatIf *>&1 | ForEach-Object { $output += $_.ToString() }
      }
      catch { $failure = $_.Exception.Message }
      ($output -join ' ') | Should -BeLike '*No disk with Number 98 found*'
      $failure | Should -BeLike '*completed with 1 issue(s)*'
    }

    It '<Script> refuses a missing manifest' -ForEach @(
      @{ Script = 'Add-DscNodeToDomain' }
      @{ Script = 'Initialize-DscNode' }
      @{ Script = 'Initialize-SoftwarePackages' }
    ) {
      { & (Join-Path $script:InitRoot ($Script + '.ps1')) -InputFile (Join-Path $script:Work 'no-such-manifest.psd1') *>$null } |
        Should -Throw -ExpectedMessage 'Missing manifest file*'
    }

    It 'Add-DscNodeToDomain refuses a manifest without a domain name' {
      $manifest = New-ConfigFile -Name 'join-no-domain' -Text "@{ DnsServers = @() }"
      { & (Join-Path $script:InitRoot 'Add-DscNodeToDomain.ps1') -InputFile $manifest *>$null } |
        Should -Throw -ExpectedMessage '*does not define a DomainName*'
    }
  }
}
