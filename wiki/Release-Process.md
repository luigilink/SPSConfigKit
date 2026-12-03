# Release Process

This page documents how to ship a new version of SPSConfigKit. SPSConfigKit is a
script kit with **no in-repo version field** — a release is defined entirely by a
`v*` git tag, the detailed `CHANGELOG.md` entry and a short release summary in
`RELEASE-NOTES.md`. `CHANGELOG.md` is the single source of truth for the detailed
list of changes. Pushing the tag triggers the GitHub release workflow
(`.github/workflows/release.yml`).

## Versioning policy

SPSConfigKit follows [Semantic Versioning 2.0](https://semver.org/spec/v2.0.0.html).

| Bump | When |
|---|---|
| MAJOR (X.0.0) | Breaking change to the `.psd1` ConfigurationData / `Secrets` schema, or a change that forces existing farms to be rebuilt. |
| MINOR (X.Y.0) | New backward-compatible capability (new optional setting, new brick/resource, provider or DSC-module bump that adds features). |
| PATCH (X.Y.Z) | Bug fix or documentation-only change. |

## Release checklist

### 1. Promote `[Unreleased]` in `CHANGELOG.md`

Move the accumulated `[Unreleased]` block to a dated section for the version
being released, and add a fresh empty `[Unreleased]` heading on top so future
PRs have somewhere to write to:

```markdown
## [Unreleased]

## [1.8.0] - 2026-MM-DD

### Added
...
### Changed
...
### Fixed
...
```

### 2. Replace `RELEASE-NOTES.md`

`RELEASE-NOTES.md` is used **verbatim** as the body of the GitHub Release. It
must stay light: a short summary of the version being released (a few lines),
plus any upgrade note that really needs attention and the trailing
`## Changelog` pointer. Do not copy the detailed Added / Changed / Fixed lists
from `CHANGELOG.md`, include an `[Unreleased]` header or stack release history.

Use an **absolute URL** for the changelog pointer: a relative link does not
resolve correctly from a GitHub Release body. Prefer a link pinned to the tag
being released, and update the version and tag in this example for each release:

```markdown
# SPSConfigKit - Release Notes

## [1.8.0] - 2026-MM-DD

A short summary of the main changes in this release.

## Changelog

See the [change log](https://github.com/luigilink/SPSConfigKit/blob/v1.8.0/CHANGELOG.md)
for the full list of changes.
```

### 3. Validate

Validate the sample ConfigurationData and the credential encryption guard-rail:

```powershell
# Structural validation of a Cfg*.psd1 against Secrets.psd1
.\tests\Invoke-ConfigDataTest.ps1 -ConfigPath .\scripts\sps\CfgAppSps.psd1

# After compiling MOFs: fail if any credential is in clear text
.\tests\Invoke-MofEncryptionTest.ps1 -MofPath .\scripts\sps\MOF
```

The `Pester Tests` workflow also runs the tests and the `CfgAppSql` / `CfgAppSwm` / `CfgAppPull` / `CfgAppPdc` / `CfgAppSps` compilation
on every pull request (see [Continuous integration and tests](#continuous-integration-and-tests)).
> [!IMPORTANT]
> These checks validate structure and encryption, not a live deployment. Before
> tagging a release, **compile and apply the kit end to end on a real (lab)
> farm** — AD/PDC, SQL, the SharePoint farm and OOS — so the tagged version is
> known to build a working farm, not just to parse.

### 4. Commit on a release branch

```bash
git checkout -b release/1.8.0
git add -A
git commit -m "release: v1.8.0"
git push -u origin release/1.8.0
```

Open a Pull Request, review, and merge to `main`.

### 5. Tag from `main`

After the PR is merged:

```bash
git checkout main
git pull
git tag v1.8.0
git push origin v1.8.0
```

The `release.yml` workflow runs automatically. It:

1. Packages `scripts/` into `SPSConfigKit-v1.8.0.zip`.
2. Publishes a GitHub Release using `RELEASE-NOTES.md` as the body.
3. Attaches the ZIP and `LICENSE` to the release.

### 6. Verify

- **Releases**: <https://github.com/luigilink/SPSConfigKit/releases> — the new release is listed with the expected body and ZIP.
- **Actions**: <https://github.com/luigilink/SPSConfigKit/actions> — `release.yml` ran green.
- **Wiki**: <https://github.com/luigilink/SPSConfigKit/wiki> — `wiki.yml` synced any `wiki/` changes pushed in the same release.

## Continuous integration and tests

### Where the tests live

All the Pester tests and their drivers are in the **`tests/`** folder at the
root of the repository, not under `scripts/`. This is deliberate: the release
workflow zips `scripts/` only, so the tests are never shipped in the release
package. The same convention is used by the other luigilink projects.

| File | Purpose |
|------|---------|
| `tests/Invoke-ConfigDataTest.ps1` + `tests/ConfigData.Tests.ps1` | Structural validation of a `Cfg*.psd1` against `Secrets.psd1` (driver + parameterised suite). |
| `tests/Invoke-MofEncryptionTest.ps1` + `tests/MofEncryption.Tests.ps1` | Fails when a compiled MOF carries a clear-text credential (driver + parameterised suite). |
| `tests/CfgAppSps.Tests.ps1`, `tests/EdgeAuthAllowlist.Tests.ps1`, `tests/SearchTopology.Tests.ps1` | Static / behavioural regression guards on `scripts/sps/CfgAppSps.ps1`. They take no parameter. |
| `tests/InitScripts.Tests.ps1`, `tests/InitScripts.Windows.Tests.ps1` | Tests of the scripts of `scripts/init` and of their manifests (see below). The first runs on any platform, the second only on an elevated Windows PowerShell 5.1 session. |
| `tests/SPSDscDashboard.Tests.ps1` | Tests of `scripts/dashboard/SPSDscDashboard.ps1`, the compliance dashboard (see below). Takes no parameter and runs on any platform. |
| `tests/CfgAppSql.Compile.Tests.ps1`, `tests/CfgAppSwm.Compile.Tests.ps1`, `tests/CfgAppPull.Compile.Tests.ps1`, `tests/CfgAppPdc.Compile.Tests.ps1`, `tests/CfgAppSps.Compile.Tests.ps1` | Compile `scripts/sql/CfgAppSql.ps1`, `scripts/swm/CfgAppSwm.ps1`, `scripts/pull/CfgAppPull.ps1`, `scripts/pdc/CfgAppPdc.ps1` and `scripts/sps/CfgAppSps.ps1`, then check the generated MOF (see below). |
| `tests/CompileTestHelpers.ps1` | Helpers shared by the `*.Compile.Tests.ps1` suites (throw-away certificates, dummy secrets, patched `.psd1`, in-process compilation, MOF parser). Not a test. |

Run the parameterless suites locally (Pester 5.3 or later):

```powershell
Install-Module Pester -MinimumVersion 5.3.0 -Scope CurrentUser -Force -SkipPublisherCheck
$config = New-PesterConfiguration
$config.Run.Path = '.\tests'
$config.Run.ExcludePath = @('*ConfigData.Tests.ps1', '*MofEncryption.Tests.ps1', '*.Compile.Tests.ps1')   # parameterised suites use their driver; Compile needs Windows PowerShell 5.1 + DSC modules
Invoke-Pester -Configuration $config
```

### The `Pester Tests` workflow

`.github/workflows/pester.yml` runs on every pull request targeting `main` that
changes `scripts/**`, `tests/**` or the workflow itself. It has three jobs, all
on `windows-latest`, and publishes the results as a check run and as an
artifact:

1. **`test`** (PowerShell 7) &mdash; the parameterless suites, then
   `Invoke-ConfigDataTest.ps1` on `scripts/sql/CfgAppSql.psd1` with
   `-SkipFilesystem` and `scripts/Secrets.sample.psd1`.
2. **`test-ps51`** (Windows PowerShell 5.1) &mdash; the same steps. The DSC
   scripts run under Windows PowerShell 5.1 in production, and a PowerShell 7
   only run can miss 5.1 incompatibilities (the .NET Framework base class
   library has fewer overloads).
3. **`compile`** (Windows PowerShell 5.1) &mdash; installs the DSC modules
   imported by the scripts under test and runs every
   `tests/*.Compile.Tests.ps1`.

The scripts under test are the ones passed to `Get-CompileSkipReason` in the
`*.Compile.Tests.ps1` files, and the pinned module versions are **read from the
`Import-DscResource` lines of those scripts**, so they are declared in a single
place (the job fails if two scripts ask for different versions of a module). They
must stay equal to `scripts/init/Initialize-DscNode.psd1`. To cover a new
script, add its `*.Compile.Tests.ps1`: the workflow needs no change.

PSScriptAnalyzer is not part of the workflow yet.

> [!NOTE]
> The ConfigData test on `CfgAppSps.psd1` is **not** run by the workflow: the
> shipped file carries the placeholder product key `XXXXX-XXXXX-XXXXX-XXXXX-XXXXX`,
> which the suite rejects on purpose. It validates a real configuration, run it
> yourself before compiling (see [Configuration](Configuration)). The SharePoint
> configuration has its own compilation test, which compiles the shipped file
> as it is, placeholder product key included (see `CfgAppSps` below).

### The init script tests

The scripts of `scripts/init` need administrator rights and change disks,
domain membership, certificates and downloads, so they are tested in two
suites: what is safe everywhere, and what can run for real on the CI runner.

**`tests/InitScripts.Tests.ps1`** (every platform; the `test` and `test-ps51`
jobs, and a workstation):

- each of the five scripts parses, has a synopsis and an example, keeps the
  parameters that the wiki documents, and keeps `#Requires -RunAsAdministrator`
  (except `Initialize-DscEncryption.ps1`, whose elevation is not asserted);
- each manifest (`Initialize-DscNode.psd1`, `Initialize-SoftwarePackages.psd1`,
  `Add-DscNodeToDomain.psd1`) loads and declares every key its script reads,
  and is read in full (a key that the script ignores fails, except `Drives` of
  `Initialize-DscNode.psd1`, which documents the data drive);
- **module versions**: every `Import-DscResource -ModuleName X -ModuleVersion Y`
  of the scripts must be installed by `Initialize-DscNode.psd1` at that exact
  version, and a module listed there that no script imports is reported as
  stale. This is the test behind the reminder "keep in sync with
  `Initialize-DscNode.psd1`" of the compilation job: bump a module in a `Cfg*.ps1`
  without bumping the manifest, and the pull request fails;
- **shared defaults**: the certificate described by `Initialize-DscNode.psd1`
  (share, `.cer` name, subject, `.pfx` named like the `.cer`) is the one that
  `Initialize-DscEncryption.ps1` produces by default; the share and the data
  drive are the ones of every shipped `Cfg*.psd1`; `Add-DscNodeToDomain.psd1`
  joins the domain and uses the DNS server of `CfgAppPdc.psd1`, with an account
  that exists in `Secrets.sample.psd1`;
- **packages to download**: every entry of `Initialize-SoftwarePackages.psd1` is
  complete (HTTPS URL, relative path, `Extract` only for disk images), the
  repository is the folder behind the share (`<data drive>\<share name>`), and
  the files and folders that the shipped configurations expect are downloaded:
  the SharePoint cumulative update, the Office Online Server update, the
  Workflow Manager installers and Service Fabric, the SQL Maintenance
  Solution script and one extracted disk image per SharePoint language pack;
- `Invoke-SPSDownload` with the transfers mocked: BITS when it works (and
  `Invoke-WebRequest` is not called), and when BITS fails a warning, the partial
  `.tmp` file removed and the `Invoke-WebRequest -UseBasicParsing` fallback.

**`tests/InitScripts.Windows.Tests.ps1`** (elevated Windows PowerShell 5.1,
tagged `Windows`; skipped elsewhere, but **failing** on GitHub Actions when
Windows PowerShell 5.1 is not elevated, so that a change of runner cannot skip it
silently):

- `Initialize-DscEncryption.ps1` is run for real in a throw-away copy of the
  scripts folder (the script patches every `Cfg*.psd1` next to its own folder,
  so the shipped files are never touched, which the test checks by hash). The
  certificate has a unique subject and is removed from `Cert:\LocalMachine\My`
  at the end, with its private key, including the key of the certificate that
  `-Force` rotated out (the script removes that certificate without its key, so
  the test records every key file it sees and deletes them even when a test
  fails). First run: one certificate with its private key and the
  document-encryption usage, a `.cer` and a `.pfx` of the same key pair, the
  wildcard `*` block of each copy patched (`PSDscAllowPlainTextPassword = $false`,
  `CertificateFile`, `Thumbprint`), the nodes kept and a `.bak` of each original.
  Second run: the certificate is reused and nothing changes. `-NoPatch` leaves
  the files alone, `-Force` without `-PfxPassword` is refused before touching the
  certificate, and `-Force` with `-PfxPassword` rotates the certificate and
  refreshes the thumbprint;
- the other scripts are only run up to their first checks, which stop before
  anything is changed: `Initialize-DscDisks.ps1` refuses a missing configuration,
  leaves the storage alone when `ManageDisks` is `$false` or when only the OS disk
  is declared, and reports a disk that does not exist (with `-WhatIf`);
  `Add-DscNodeToDomain.ps1`, `Initialize-DscNode.ps1` and
  `Initialize-SoftwarePackages.ps1` refuse a missing manifest, and the first one a
  manifest without a domain name. The real disk, domain, Chocolatey, module and
  download steps are not tested.

### The dashboard tests

`tests/SPSDscDashboard.Tests.ps1` tests `scripts/dashboard/SPSDscDashboard.ps1`
without a pull server, a Scheduled Task or administrator rights, so it runs in
the `test` and `test-ps51` jobs and on a workstation. The script runs its
action at the bottom of the file and cannot be dot-sourced: the test reads the
script with the PowerShell parser, loads its functions and tests them one by
one, then also runs the script itself in a child process (the same PowerShell
host as the tests) on `scripts/dashboard/samples/mock-data.json`.

- **Helpers**: `Get-SettingValue` (a setting that is `0` or empty is kept, not
  replaced by the default), `ConvertTo-HtmlText` (the ampersand is encoded
  first, so nothing is encoded twice), `Format-DscTimestamp` (a dash for no
  value, the 1899 sentinel date, any date before 2000 and invalid text),
  `Format-DscError` (message and code of a JSON error entry, plain text
  unescaped) and `ConvertFrom-DscStatusData` (the array holding one JSON string
  of the pull server, and the doubly encoded variant).
- **`ConvertTo-NodeCompliance`**: Unresponsive (no report, or only
  `LocalConfigurationManager` reports), Compliant, NonCompliant (the state of a
  resource comes from the list it was reported in, and a resource present in both
  lists counts once, as drifted), Failed (a `Failure` status, or errors in the
  report), Stale (a report with no resource is never shown as compliant), the
  latest report chosen by start time whatever the order, the last completed
  report kept while a newer check is in progress, and the expected state of each
  of the five nodes of the mock data.
- **`ConvertTo-DashboardHtml`**: counts and percentage, order of the rows
  (Failed, then drifted, then compliant), drift ratio, the empty farm, the kit
  version shown only when set, and the HTML is **self-contained** (no external
  script, stylesheet or URL) and **encoded**: a node name, an error or a heading
  containing markup never reaches the page as markup.
- **`Get-DscNodeData`** and **`Invoke-DscPullApi`** with the web call mocked:
  the manifest entries read (an unreadable file and an entry without `AgentId`
  are skipped with a warning), the keyed `Nodes(AgentId='...')/Reports` URL, the
  `MaxReportsPerNode` cap on the newest reports, a node kept with no report when
  the pull server fails for it, the error messages, and the headers and the
  `-SkipCertificateCheck` switch of the REST call (PowerShell 7 only; Windows
  PowerShell 5.1 uses a process-wide certificate callback that the test does not
  install).
- **`Invoke-DashboardGenerate`** with live data, where the reports are a
  hashtable keyed by agent id (the mock file gives an object instead, so the
  script run below does not cover that path).
- **`SPSDscDashboard.psd1`**: the shipped file declares every documented
  setting, and the script reads exactly the keys of the file (a setting that the
  script ignores, or that the script expects and the file lacks, fails the test).
- **The script run**: the shipped `.psd1` with only `MockDataPath` and
  `OutputPath` changed produces the HTML file as UTF-8 with BOM; the title is
  encoded; a refresh interval under 30 minutes is refused and 30 accepted; a
  missing settings file, a missing mock file, no node source and an unknown
  action fail with a clear message.
- **`-Action Install` / `Uninstall`**: outside an elevated Windows session they
  must fail. In an elevated Windows session (the CI runner) `Install -WhatIf`
  must register nothing and `Uninstall` must report that the task does not
  exist; the manifest path of that test is a UNC path, so no folder and no SMB
  share is created. The real registration of the task and the SMB share are not
  tested.

### The compilation tests

`tests/CfgAppSql.Compile.Tests.ps1`, `tests/CfgAppSwm.Compile.Tests.ps1`,
`tests/CfgAppPull.Compile.Tests.ps1`, `tests/CfgAppPdc.Compile.Tests.ps1` and
`tests/CfgAppSps.Compile.Tests.ps1`
prove that the SQL, SharePoint Workflow Manager, pull server, domain controller and SharePoint configurations
**compile** and that the MOF contains what it should. They need no real secret
and never read `scripts/Secrets.psd1`. For the duration of the run each one
(through `tests/CompileTestHelpers.ps1`):

- creates a throw-away DSC document-encryption certificate (same type as
  `Initialize-DscEncryption.ps1`) and throw-away TLS certificates (SQL, SWM, pull, SharePoint, Central Administration, Office Online),
  exports their `.cer` to a temporary folder acting as the install share, and
  removes them from the certificate store afterwards;
- generates a dummy `Secrets.psd1` with random passwords (for `CfgAppSps`, from
  `scripts/Secrets.sample.psd1`: every account and user of the sample is kept
  and only its password is replaced, so the test follows the secrets the
  configuration really expects);
- patches a **temporary copy** of the shipped `.psd1`: share path, the
  encryption certificate and thumbprint, `PSDscAllowPlainTextPassword = $false`,
  plus the edits of the variant under test (see below). The shipped drive
  letters (`F:` for data, `G:` for logs) are kept even though the runner has
  neither: the scripts build the paths of the target node as plain strings
  (`Join-NodePath`), so the MOF can be compiled on a machine that does not have
  the drives of the node. The test of the pull server is the exception, see
  `CfgAppPull`.

#### CfgAppSql

Four variants are compiled and the MOF is checked:

| Variant | Checked |
|---------|---------|
| Shipped defaults | Expected resources (services, firewall rules, `SqlSetup`, protocols, logins, roles, memory, MaxDop, certificate import, forced encryption, firewall), their `DependsOn` chain, no dangling `DependsOn`, no Maintenance Solution resource, every credential is a CMS blob, `ContentType="PasswordEncrypted"`, no dummy password in clear text. |
| `InstallMaintenanceSolution = $true`, no schedule | `MIDDLEWARE_SqlMaintenanceSolution` and its test script present, with their `DependsOn`; **no** `MIDDLEWARE_SqlMaintenanceSchedules`. |
| Maintenance Solution + example schedules | `MIDDLEWARE_SqlMaintenanceSchedules` and its three SQL files present and chained after the Maintenance Solution; the embedded script creates the schedules; no clear-text password. |
| Schedules declared, Maintenance Solution disabled | No Maintenance Solution or schedule resource at all. |

The SQL variants patch `InstallMaintenanceSolution` and uncomment the `Schedules`
example of the `.psd1` (so the example shipped in the file is itself kept
compilable).

#### CfgAppSwm

Two variants are compiled:

| Variant | Checked |
|---------|---------|
| Shipped defaults (`SslCertificateName` set) | Expected resources (IIS prerequisites, sources copy, Service Fabric, SWM client and server, SQL alias, Service Bus and Workflow Manager farms and hosts, SSL certificate import / binding / key access, firewall), the `DependsOn` chain in installation order, no dangling `DependsOn`, the SSL certificate thumbprint bound (not the all-zero error placeholder), every credential encrypted, the farm secrets (`SWM`, `SWMCertKey`) encrypted for the Script resources, no dummy password in clear text. |
| `SslCertificateName` removed | No `PfxImport`, `SetSslCertificate` or `GrantSslKeyAccess` resource, and `[Log]MIDDLEWARE_SWM_Completed` (the marker the SharePoint master waits for, see [Configuration](Configuration)) depends only on the workflow host registration. |

#### CfgAppPull

Two variants are compiled:

| Variant | Checked |
|---------|---------|
| Shipped defaults | Expected resources (IIS prerequisites and clean-up, IIS and HTTPERR logging, `xDscWebService`, the three request-size settings, registration key file, firewall rule, application pool identity, `SoftwarePackagesShare` folder and `SmbShare`), the `DependsOn` chain (features before the pull service, settings after it), no dangling `DependsOn`, the pull certificate thumbprint used by the PFX import and by the HTTPS endpoint (not the all-zero error placeholder), the PFX path and the published share path in the local `SoftwarePackages` folder, the share readable by `Authenticated Users` only, every credential encrypted, no dummy password in clear text. |
| `SoftwarePackagesShare.ReadAccess` overridden | The `SmbShare` resource grants read access to the listed accounts only. |

Unlike the other suites, this one also stages the `.cer` in a temporary folder
directly under the system drive (`C:\CfgCompilePull<8 hex digits>`, removed at
the end of the run): the pull server reads its certificates locally, from the
Data drive and the last segment of `SourcePath`, not from the UNC share, and the
test checks that derivation. For that reason it is the only suite that replaces
the data and log drive letters of the temporary `.psd1` by the system drive
(`-SystemDriveLetters` of `New-CompileConfigFile`), because the script really
reads a file from that drive while compiling.

The registration key is written in clear text in the `File` resource that
publishes `RegistrationKeys.txt` (the file has to contain it): the test does not
treat it as a secret.

#### CfgAppPdc

The variants below are compiled (the secrets file carries the credential containers
with `IsAdAccount = $False`, three domain service accounts, `IISAPP` among them, and one user):

| Variant | Checked |
|---------|---------|
| Shipped defaults | Expected resources (forest creation, reboot and readiness wait, the two organizational units, the `DnsRecordA` DNS records, the Edge policy GPO, the service-account and user `ADUser` resources, the AD sync `ADObjectPermissionEntry`, the certificate authority, its readiness wait, and for each of the six certificates the request and the `.cer` / `.pfx` exports), the credential containers **not** provisioned as AD users, the `DependsOn` chain (everything that needs the domain waits for `WaitForDCReady`), no dangling `DependsOn`, the exported certificate paths derived from the share root, the DNS records and the Edge policies carried by their resources, no `ADServicePrincipalName` (the shipped web application is `NTLM`), every credential encrypted, no dummy password in clear text. |
| `ApplyEdgePolicies = $False` | No Edge policy GPO, while the organizational units and the accounts are still provisioned (regression guard of #88). |
| `IsADCServer = $False` | No certificate authority, `Certreq` or `CertificateExport` resource, and the domain is still built. |
| Web application with `Authentication = 'Kerberos'` (#138) | Exactly two `ADServicePrincipalName` resources, `HTTP/sharepoint` and `HTTP/sharepoint.contoso.com`, on the `IISAPP` account (`sAMAccountName`), each after the `ADUser` of `IISAPP`; the A record still published; no dangling `DependsOn`. |

Four invalid web application settings are also compiled and must **fail** with a message that names the setting and
leave **no node MOF**: an unknown `Authentication`, two Kerberos web applications on the same host name (duplicate SPN),
a Kerberos host name without an A record in `DnsRecords`, a Kerberos host name outside the domain.

#### CfgAppSps

The shipped farm is compiled (APP1 master, WFE1 web front end with the
distributed cache, SCH1 search, OOS1 Office Online Server) and each node's MOF
is checked separately, then variants of the configuration are compiled
from temporary copies of the `.psd1`, and finally invalid configurations are
compiled to check that the compilation stops.

##### Shipped farm

| Check | Detail |
|-------|--------|
| Resources per role | Every node contains the common resources (services, firewall scripts, RSAT, completion marker); the three SharePoint nodes the installation chain (prerequisites, binaries, language pack, cumulative update, SQL aliases, CredSSP, SQL certificate trust, IIS); the master the farm, managed accounts, certificates, service applications, web application, sites, My Site, user profile and Office Online binding; the search node the search service application, topology and content sources; the OOS node the installation and farm. |
| Role split | Each group of resources exists on its nodes only and on no other node: the master resources on the master, the join and its wait on the two other SharePoint nodes, the search resources on the search node, the OOS resources on the OOS node, the SharePoint installation on the three SharePoint nodes. Nothing disabled or unused in the shipped farm (Workflow Manager, Edge allowlist, wait for secondary search nodes, OOS join) appears in any MOF. The farm is exactly four node MOFs, each with an LCM meta MOF carrying the encryption certificate. |
| Farm settings | `ServerRole`, `RunCentralAdmin` and `DatabaseConnectionEncryption` of each `SPFarm`, without `DatabaseServerCertificateHostName` while no host name is configured; Central Administration over HTTPS (URL, port, outgoing e-mail URL, binding script with the certificate thumbprint and a setup credential encrypted). |
| Distributed cache | Provisioned (`Present`, in order, only the cache node in `ServerProvisionOrder`) on the cache node and removed (`Absent`) on the others, each after its farm creation or join (#75). |
| Ordering | The `DependsOn` chains of the installation (the joining nodes also wait for the cumulative update) and of the Office Online Server chain (binaries, language pack, cumulative update for `AllServers`, certificate, farm); each non-master node waits (`WaitForAll`) for the farm marker of the master before joining; the search service application waits for the farm join of the search node. No dangling `DependsOn` in any MOF. |
| Accounts and sync | Only the allowlisted managed accounts and the two SharePoint certificates on the master; the AD import connection (forest, organizational unit) after the user profile service. |
| Search topology | The six components are placed on the search node only, and the index directory is derived from the data drive. |
| Certificates | The SQL certificate trusted in `LocalMachine\Root` on every SharePoint node, the thumbprint of the web application and Office Online Server certificates, no all-zero error placeholder in any MOF, PFX paths derived from the share root. |
| Secrets | Every credential of every MOF is encrypted and no dummy password appears in clear text. |

##### Variants

| Variant | Checked |
|---------|---------|
| Two-server farm: the search node removed, the master as `ApplicationWithSearch` with the six search flags (#52, #54) | MOFs for the master, the web front end and OOS only; the master holds the master and the search resources and its `SPFarm` has the `ApplicationWithSearch` role; the six topology components are on the master only; the search service application waits for the master completion (not for a joined search node) and nothing waits for secondary search nodes; no search resource on the web front end. |
| Workflow Manager enabled (#112) | On every SharePoint node, the client is copied from `SWM\BIN` of the share and installed (product id) in order; on the master only, the waits for the SWM server marker (`[Log]MIDDLEWARE_SWM_Completed` of `SWM1`) and for the client marker of the two other nodes, then `SPWorkflowService` after the master completion, the client and both waits, with the host URI, the site URL and `AllowOAuthHttp`. |
| SQL connection encryption `Mandatory` with the certificate host name | The level and `DatabaseServerCertificateHostName` on the `SPFarm` of the master and of both joining nodes. |
| Optional blocks: Central Administration over HTTP on another port, no My Site, no Office Online Server, Edge allowlist enabled | Three node MOFs; no Office Online Server resource anywhere (trust, WOPI binding, suppression); no Central Administration certificate binding, the port, no URL and the HTTP e-mail URL; no quota template or personal-site content database while the My Site host stays; the Edge allowlist registry value on every node, before the completion marker. |
| Web application with `Authentication = 'Kerberos'` (#138) | On the master, an `SPWebAppAuthentication` for the Default zone with Windows authentication `Kerberos`, after the web application, which keeps the `IISAPP` account and its certificate / SNI binding; on the three SharePoint nodes (not on Office Online Server), the `WebConfigProperty` that sets `useAppPoolCredentials` in `applicationHost.config`, after the prerequisites; no dangling `DependsOn`. The shipped farm contains none of these resources. |
| `FormsAuth` with and without `Kerberos` (#138) | One `SPWebAppAuthentication` resource carrying the FBA mode and the Windows mode, `NTLM` unless the web application is Kerberos (then `Kerberos`, and no second authentication resource). |

##### Invalid configurations

The fail-fast guards of `CfgAppSps.ps1` exist so that a wrong `.psd1` stops at
compilation with a clear message instead of producing a MOF that fails on the
farm. Each case below is compiled from a temporary copy of the shipped file and
must **fail**, with a message that names the offending setting, and must leave
**no node MOF** in the output folder.

| Invalid configuration | Message names |
|-----------------------|---------------|
| Unknown `SQL.DatabaseConnectionEncryption` level | the level and the valid values |
| `Mandatory` or `Strict` without `SQL.DatabaseServerCertificateHostName` | the level and the missing host name |
| An Office Online Server node missing from `OOS.AllServers` | `OOS.AllServers` and the node |
| Workflow enabled with a missing setting | the missing setting |
| `http` Workflow `HostUri` without `AllowOAuthHttp` | `HostUri` and `AllowOAuthHttp` |
| HTTPS Central Administration without the `SharePointAdminCert` certificate | the certificate name |
| `SQL.CertificateName` that is not an `ADC.certificates` entry | the certificate name |
| User profile sync account that is not in the `DOMAIN\user` form | `SyncAccount` and its user name |
| My Site: web application URL matching no web application, host location outside the My Site web application, quota larger than the content database, quota warning above the quota, maximum site count of zero, warning site count above the maximum, number of databases of zero | the setting and the values involved |
| Credentials without the document encryption certificate (`PSDscAllowPlainTextPassword = $false` and no `CertificateFile` / `Thumbprint`) | the DSC refusal to store passwords as plain text |
| Unknown web application `Authentication` (#138) | the web application, the value and the valid values |
| Missing configuration file, missing secrets file | `Missing <path>` |

The shipped drive letters are kept, so the checks tell the data drive from the
log drive: for example the search index directory is under `F:\OfficeServer`
and the Workflow Manager client is copied to `F:\SoftwarePackages\SWM\BIN`.

#### Running and skipping

The suites are tagged `Compile` and **skip themselves** (they never fail) unless
they run in Windows PowerShell 5.1, elevated, with the pinned DSC modules installed.
That is why it is silent on a PowerShell 7 or macOS/Linux workstation. The
`compile` job turns an all-skipped run into a failure, so a missing prerequisite
on the runner cannot produce a misleading green check.

To run it on a Windows lab machine (elevated Windows PowerShell 5.1, DSC modules
installed with `Initialize-DscNode.ps1`). The test patches a temporary copy of
the `.psd1`, so it also works after `Initialize-DscEncryption.ps1` has set the
encryption certificate in the shipped file, but it expects the shipped layout
of the `.psd1` (it fails with `Pattern not found` when a patched line is gone):

```powershell
Import-Module Pester -MinimumVersion 5.3.0
Invoke-Pester -Path .\tests\CfgAppSql.Compile.Tests.ps1, .\tests\CfgAppSwm.Compile.Tests.ps1, .\tests\CfgAppPull.Compile.Tests.ps1, .\tests\CfgAppPdc.Compile.Tests.ps1, .\tests\CfgAppSps.Compile.Tests.ps1 -Output Detailed
```

## Undoing a release

If you tagged too early:

```bash
git tag -d v1.8.0
git push origin --delete v1.8.0
```

Then delete the auto-created Release on GitHub, fix what needs fixing, commit,
and re-tag from the new HEAD.

> ⚠️ **Don't move a published tag** that has been live for more than a few
> minutes. Prefer publishing a `vX.Y.(Z+1)` patch release instead of rewriting
> `vX.Y.Z`.

## See also

- [Keep a Changelog](https://keepachangelog.com/en/1.0.0/)
- [Semantic Versioning 2.0](https://semver.org/spec/v2.0.0.html)
- [Getting Started](Getting-Started)
- [Configuration](Configuration)
- [Securing Credentials](Securing-Credentials)
