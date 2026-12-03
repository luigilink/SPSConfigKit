# Helpers shared by the tests/*.Compile.Tests.ps1 suites (dot-sourced in BeforeDiscovery / BeforeAll).
# Details: wiki/Release-Process.md ("The compilation tests").

function Get-DscModuleRequirement {
  param([Parameter(Mandatory = $true)] [string] $ScriptPath)
  $text = Get-Content -LiteralPath $ScriptPath -Raw
  @([regex]::Matches($text, '(?m)^\s*Import-DscResource\s+-ModuleName\s+(?<n>\S+)\s+-ModuleVersion\s+(?<v>\S+)') |
      ForEach-Object { [pscustomobject]@{ Name = $_.Groups['n'].Value; Version = [version]$_.Groups['v'].Value } })
}

# Returns the reason why the script cannot be compiled here, or $null.
function Get-CompileSkipReason {
  param([Parameter(Mandatory = $true)] [string] $ScriptPath)
  if ($PSVersionTable.PSEdition -ne 'Desktop') {
    return 'DSC configurations are compiled with Windows PowerShell 5.1 only'
  }
  $administrator = [Security.Principal.WindowsBuiltInRole]::Administrator
  if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole($administrator)) {
    return 'the configuration scripts require an elevated session (#Requires -RunAsAdministrator)'
  }
  $required = @(Get-DscModuleRequirement -ScriptPath $ScriptPath)
  if ($required.Count -eq 0) {
    return "no Import-DscResource line found in $ScriptPath"
  }
  $missing = @($required | Where-Object {
      $wanted = $_
      -not (Get-Module -ListAvailable -Name $wanted.Name | Where-Object { $_.Version -eq $wanted.Version })
    } | ForEach-Object { '{0} {1}' -f $_.Name, $_.Version })
  if ($missing.Count -gt 0) {
    return 'missing DSC modules: ' + ($missing -join ', ')
  }
  return $null
}

# Regex replace that fails loudly when the shipped psd1 no longer matches.
# {G1} in the replacement is the first capture group (avoids '$' escaping issues).
function Edit-Text {
  param([string] $Text, [string] $Pattern, [string] $Replacement)
  if ($Text -notmatch $Pattern) { throw "Pattern not found in the shipped psd1 (did it change?): $Pattern" }
  $evaluator = [System.Text.RegularExpressions.MatchEvaluator] {
    param($m)
    if ($Replacement.Contains('{G1}') -and -not $m.Groups[1].Success) { throw "Replacement uses {G1} but the pattern has no capture group 1: $Pattern" }
    $Replacement.Replace('{G1}', $m.Groups[1].Value)
  }
  return [regex]::Replace($Text, $Pattern, $evaluator, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
}

# Creates a temporary folder holding a throw-away DSC encryption certificate (.cer), the public
# .cer of each name in -ShareCertificate (in a "share" sub-folder) and a Secrets.psd1 with random
# passwords for -Account (hashtables with Name and UserName; IsAdAccount = $false marks a credential
# container) and -User (hashtables with Name, UserName, DisplayName, GivenName, SurName).
# With -SecretsTemplate (e.g. scripts/Secrets.sample.psd1) the dummy secrets keep every entry of the
# template and only replace each Password with a random value. Nothing real is read or written.
function New-CompileTestEnvironment {
  param(
    [hashtable[]] $Account = @(),
    [string[]] $ShareCertificate = @(),
    [hashtable[]] $User = @(),
    [string] $SecretsTemplate
  )
  if ($SecretsTemplate -and ($Account.Count -gt 0 -or $User.Count -gt 0)) { throw 'Use either -SecretsTemplate or -Account / -User, not both.' }
  if (-not $SecretsTemplate -and $Account.Count -eq 0) { throw 'Either -SecretsTemplate or -Account is required.' }
  $work = Join-Path ([System.IO.Path]::GetTempPath()) ('CfgCompile-' + [guid]::NewGuid().ToString('N'))
  $share = Join-Path $work 'share'
  New-Item -ItemType Directory -Path $share -Force | Out-Null
  $certificates = @()
  try {
    # Same certificate type as scripts/init/Initialize-DscEncryption.ps1.
    $docCert = New-SelfSignedCertificate -Type DocumentEncryptionCertLegacyCsp -Subject 'CN=SPSConfigKit CI DSC Encryption' `
      -HashAlgorithm SHA256 -NotAfter (Get-Date).AddDays(2) -CertStoreLocation Cert:\CurrentUser\My
    $certificates += $docCert
    $dscCerPath = Join-Path $work 'DscEncryption.cer'
    Export-Certificate -Cert $docCert -FilePath $dscCerPath | Out-Null

    # Only the public .cer is read at compile time.
    $thumbprints = @{}
    foreach ($name in $ShareCertificate) {
      $cert = New-SelfSignedCertificate -DnsName ($name.ToLowerInvariant() + '.contoso.local') -NotAfter (Get-Date).AddDays(2) -CertStoreLocation Cert:\CurrentUser\My
      $certificates += $cert
      $thumbprints[$name] = $cert.Thumbprint
      Export-Certificate -Cert $cert -FilePath (Join-Path $share ($name + '.cer')) | Out-Null
    }

    $passwords = New-Object System.Collections.Generic.List[string]
    if ($SecretsTemplate) {
      $evaluator = [System.Text.RegularExpressions.MatchEvaluator] {
        param($m)
        $password = 'Dummy-' + [guid]::NewGuid().ToString('N')
        $passwords.Add($password)
        return $m.Groups[1].Value + "'" + $password + "'"
      }
      $template = Get-Content -LiteralPath $SecretsTemplate -Raw -ErrorAction Stop
      $secretsText = [regex]::Replace($template, "(?m)^([ \t]*Password[ \t]*=[ \t]*)'(?:''|[^'])*'", $evaluator, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    }
    else {
      $secretsText = "@{`r`n  serviceAccounts = @(`r`n"
      foreach ($item in $Account) {
        $password = 'Dummy-' + [guid]::NewGuid().ToString('N')
        $passwords.Add($password)
        $adFlag = if ($item.ContainsKey('IsAdAccount') -and -not $item.IsAdAccount) { '; IsAdAccount = $false' } else { '' }
        $secretsText += "    @{ Name = '$($item.Name)'; UserName = '$($item.UserName)'; Password = '$password'$adFlag }`r`n"
      }
      $secretsText += "  )`r`n"
      if ($User.Count -gt 0) {
        $secretsText += "  users = @(`r`n"
        foreach ($item in $User) {
          $password = 'Dummy-' + [guid]::NewGuid().ToString('N')
          $passwords.Add($password)
          $secretsText += "    @{ Name = '$($item.Name)'; UserName = '$($item.UserName)'; DisplayName = '$($item.DisplayName)'; GivenName = '$($item.GivenName)'; SurName = '$($item.SurName)'; Password = '$password' }`r`n"
        }
        $secretsText += "  )`r`n"
      }
      $secretsText += "}`r`n"
    }
    $secretsPath = Join-Path $work 'Secrets.psd1'
    [System.IO.File]::WriteAllText($secretsPath, $secretsText, (New-Object System.Text.UTF8Encoding $true))
    # Every account and user of the generated file must carry one of the dummy passwords.
    $parsed = Import-PowerShellDataFile -LiteralPath $secretsPath
    $entries = @($parsed.serviceAccounts) + @($parsed.users | Where-Object { $_ })
    $kept = @($entries | Where-Object { $_.Password -notin $passwords })
    if ($entries.Count -eq 0 -or $kept.Count -gt 0) {
      throw ('The generated secrets file keeps a password that is not a dummy: ' + (($kept | ForEach-Object { $_.Name }) -join ', '))
    }

    return [pscustomobject]@{
      Work           = $work
      Share          = $share
      DscCerPath     = $dscCerPath
      DscThumbprint  = $docCert.Thumbprint
      Thumbprint     = $thumbprints
      SecretsPath    = $secretsPath
      DummyPasswords = @($passwords)
      Certificates   = $certificates
    }
  }
  catch {
    Remove-CompileTestEnvironment -Environment ([pscustomobject]@{ Work = $work; Certificates = $certificates })
    throw
  }
}

function Remove-CompileTestEnvironment {
  param($Environment)
  if (-not $Environment) { return }
  foreach ($cert in $Environment.Certificates) {
    Remove-Item -LiteralPath ('Cert:\CurrentUser\My\' + $cert.Thumbprint) -Force -ErrorAction SilentlyContinue
  }
  if ($Environment.Work -and (Test-Path -LiteralPath $Environment.Work)) {
    Remove-Item -LiteralPath $Environment.Work -Recurse -Force -ErrorAction SilentlyContinue
  }
}

# Builds a patched copy of a shipped Cfg*.psd1 and returns its path. -Transform receives the
# patched text (plus -TransformArgument, splatted by name) and returns the text to write.
# The shipped data and log drive letters are kept unless -SystemDriveLetters is given (only for a
# script that reads files from the node drives while compiling).
function New-CompileConfigFile {
  param(
    [Parameter(Mandatory = $true)] $Environment,
    [Parameter(Mandatory = $true)] [string] $ConfigPath,
    [Parameter(Mandatory = $true)] [string] $Name,
    [scriptblock] $Transform,
    [hashtable] $TransformArgument = @{},
    [switch] $SystemDriveLetters
  )
  $text = (Get-Content -LiteralPath $ConfigPath -Raw) -replace "`r`n", "`n"
  $cerLiteral = $Environment.DscCerPath.Replace("'", "''")
  $shareLiteral = $Environment.Share.Replace("'", "''")
  $systemDriveLetter = $env:SystemDrive.Substring(0, 1)

  # Always encrypt with the test certificate, whatever Initialize-DscEncryption.ps1 already wrote.
  $text = $text -replace '(?m)^[ \t]*(CertificateFile|Thumbprint)[ \t]*=.*\n', ''
  $text = Edit-Text $text '(?m)^([ \t]*)PSDscAllowPlainTextPassword[ \t]*=[ \t]*\$(True|False)[ \t]*$' (
    "{G1}PSDscAllowPlainTextPassword = `$false`r`n{G1}CertificateFile = '$cerLiteral'`r`n{G1}Thumbprint = '$($Environment.DscThumbprint)'")
  $text = Edit-Text $text "(?m)^([ \t]*SourcePath[ \t]*=[ \t]*)'\\\\PULL\\Softwarepackages'" "{G1}'$shareLiteral'"
  if ($SystemDriveLetters) { $text = Edit-Text $text "Letter = '[FG]'" "Letter = '$systemDriveLetter'" }
  if ($Transform) { $text = & $Transform -Text $text @TransformArgument }

  $path = Join-Path $Environment.Work ($Name + '.psd1')
  [System.IO.File]::WriteAllText($path, $text, (New-Object System.Text.UTF8Encoding $true))
  return $path
}

# Compiles the configuration script in-process and returns the folder holding the MOF.
function Invoke-CompileConfiguration {
  param(
    [Parameter(Mandatory = $true)] $Environment,
    [Parameter(Mandatory = $true)] [string] $ScriptPath,
    [Parameter(Mandatory = $true)] [string] $ConfigFile,
    [Parameter(Mandatory = $true)] [string] $Name
  )
  $outputPath = Join-Path $Environment.Work ('MOF-' + $Name)
  & $ScriptPath -inputFile $ConfigFile -secretsFile $Environment.SecretsPath -OutputPath $outputPath | Out-Null
  return $outputPath
}

# One object per DSC resource instance of a MOF: Id ([Type]Name) and DependsOn.
function Get-MofResource {
  param([string] $Path)
  $text = Get-Content -LiteralPath $Path -Raw
  foreach ($block in @($text -split '(?m)^instance of ' | Select-Object -Skip 1)) {
    if ($block -notmatch 'ResourceID\s*=\s*"(?<id>[^"]+)"') { continue }
    $id = $Matches['id']
    $dependsOn = @()
    if ($block -match '(?s)DependsOn\s*=\s*\{(?<list>.*?)\}\s*;') {
      $dependsOn = @([regex]::Matches($Matches['list'], '"([^"]+)"') | ForEach-Object { $_.Groups[1].Value })
    }
    [pscustomobject]@{ Id = $id; DependsOn = $dependsOn; Text = $block }
  }
}

# Same extraction as tests/MofEncryption.Tests.ps1.
function Get-MofPassword {
  param([string] $Text)
  $rx = [regex]::new('Password\s*=\s*"(?<val>(?:[^"\\]|\\.)*)"', [System.Text.RegularExpressions.RegexOptions]::Singleline)
  foreach ($m in $rx.Matches($Text)) { $m.Groups['val'].Value }
}

# DependsOn targets that are not a resource of the MOF.
function Get-DanglingDependsOn {
  param($Resource)
  $ids = @($Resource | ForEach-Object { $_.Id })
  @($Resource | ForEach-Object { $_.DependsOn } | Where-Object { $_ -notin $ids } | Select-Object -Unique)
}

# Value of a simple property of a resource block (see Get-MofResource): the decoded string, or the
# decoded items of an array. Not meant for multi-line script bodies.
function Get-MofValue {
  param([string] $Block, [string] $Name)
  $match = [regex]::Match($Block, '(?ms)^[ \t]*' + [regex]::Escape($Name) + '[ \t]*=[ \t]*(?<v>.*?);[ \t]*\r?$')
  if (-not $match.Success) { return $null }
  $value = $match.Groups['v'].Value.Trim()
  $decode = { param($text) ($text -replace '\\\\', '\') -replace '\\"', '"' }
  if ($value.StartsWith('{')) {
    return @([regex]::Matches($value, '"((?:[^"\\]|\\.)*)"') | ForEach-Object { & $decode $_.Groups[1].Value })
  }
  return (& $decode $value.Trim('"'))
}

# Credential referenced by a property of a resource block: its user name and whether its password is a CMS blob.
function Get-MofCredential {
  param([string] $MofText, [string] $Block, [string] $Property)
  $reference = [regex]::Match($Block, [regex]::Escape($Property) + '\s*=\s*\$(?<alias>MSFT_Credential\w+)')
  if (-not $reference.Success) { return $null }
  $alias = [regex]::Escape($reference.Groups['alias'].Value)
  $body = [regex]::Match($MofText, '(?s)instance of MSFT_Credential as \$' + $alias + '\s*\{(?<body>.*?)\};').Groups['body'].Value
  [pscustomobject]@{
    UserName  = [regex]::Match($body, 'UserName\s*=\s*"(?<v>[^"]*)"').Groups['v'].Value -replace '\\\\', '\'
    Encrypted = $body -match 'Password\s*=\s*"-----BEGIN CMS-----'
  }
}

