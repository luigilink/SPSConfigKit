# Change log for SPSConfigKit

The format is based on and uses the types of changes according to [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- Kerberos authentication for the SharePoint web applications, opt-in per web application (#138)
  - New key `Authentication = 'NTLM' | 'Kerberos'` on each web application: `NonNodeData.SharePoint.WebApplications[*]`
    in `CfgAppSps.psd1` and the new optional `NonNodeData.WebApplications[*]` (`Name`, `HostName`, `Authentication`)
    in `CfgAppPdc.psd1`. `NTLM` is the default (also when the key is omitted) and configures nothing, so an existing
    farm and the shipped `.psd1` files (which carry `Authentication = 'NTLM'` as a sample) compile the same MOF.
  - `CfgAppPdc` registers the SPNs `HTTP/<host>` and `HTTP/<host>.<DomainName>` of each Kerberos web application on the
    shared `IISAPP` application pool account (`ADServicePrincipalName` of `ActiveDirectoryDsc` 6.7.1, after the
    `ADUser` resource that creates the account). The compilation fails on an invalid value, a missing `IISAPP`
    account, a `HostName` outside the domain, a host name without an A record in `NonNodeData.DnsRecords` (a CNAME
    does not work with Kerberos) and a duplicate SPN. `CfgAppSps` does not check the SPNs.
  - `CfgAppSps` sets the Windows authentication of the Default zone to Kerberos (`SPWebAppAuthentication`,
    `WindowsAuthMethod = 'Kerberos'`) and the compilation fails on an invalid value. For a web application with
    `FormsAuth`, the Windows authentication of the same `SPWebAppAuthentication` resource follows the setting (it was
    always NTLM). It also sets `useAppPoolCredentials` in the IIS `windowsAuthentication` section of every SharePoint
    server (`WebConfigProperty`) so that kernel-mode authentication decrypts the tickets with the application pool
    identity in a multi-server farm.
  - New wiki section "Kerberos web applications" (`Configuration`) and a validation procedure in `Usage`
    (`setspn -L`, `setspn -X`, `klist`, browser test, going back to NTLM). The default zone only: other zones, a
    dedicated account per web application and constrained delegation are not covered.
  - `tests/CfgAppPdc.Compile.Tests.ps1` and `tests/CfgAppSps.Compile.Tests.ps1` cover the Kerberos variants (SPN and
    authentication resources), FBA with Kerberos, the invalid values and the duplicate SPN, and that the shipped
    defaults still create none of these resources; `tests/ConfigData.Tests.ps1` checks the value. The changes are only
    validated by compilation and static checks, not on a real farm (SPN registration, tickets and the browser test need a
    lab farm).

## [1.11.0] - 2026-12-03

### Changed

- Remove duplicated and replaceable `Script` DSC resources (#145)
  - `SYSTEM_EnableFileAndPrinterSharing` and `SYSTEM_EnableRemoteEventLogManagement` were copied identically in
    `CfgAppPdc`, `CfgAppPull`, `CfgAppSps`, `CfgAppSql` and `CfgAppSwm`. They are replaced by `Firewall` resources
    from `NetworkingDsc` (already pinned; now also imported by `CfgAppPdc`), one per built-in rule (16 rules of
    *File and Printer Sharing* on the `Domain` profile, 3 of *Remote Event Log Management* on `Any`, names taken from
    `Get-NetFirewallRule -DisplayGroup` on a Windows Server), declared once in `scripts/common/SystemFirewall.Resources.ps1`
    and dot-sourced by each configuration at the same place of its "For All servers" Node block. The resource ids
    change to `SYSTEM_FileAndPrinterSharing_<rule>` and `SYSTEM_RemoteEventLogManagement_<rule>`. Unlike the former
    `Set-NetFirewallRule -DisplayGroup`, `Firewall` would create a rule missing from the OS as an unrestricted allow rule, so a
    single `Script` check, `SYSTEM_FirewallBuiltInRulesCheck`, makes the apply fail (and skips the firewall resources,
    which depend on it) when one of the 19 built-in rules is not found on the node.
  - `SYSTEM_ADS_DnsRecord_*` (`CfgAppPdc`) use `DnsRecordA` from the new pinned module `DnsServerDsc` 3.0.3 instead of
    interpolated `Script` strings. Unlike the former remove-then-add script, a changed `IPAddress` adds the new A
    record and leaves the old one in place (remove it by hand).
  - `PULLSERVER_SoftwarePackagesShare` (`CfgAppPull`) uses `SmbShare` from `ComputerManagementDsc` (already pinned)
    with the same name, path and permissions (`BUILTIN\Administrators` full access, read access from
    `SoftwarePackagesShare.ReadAccess`, `Authenticated Users` by default); a share whose path differs is recreated
    (`Force`).
  - `DnsServerDsc` is added to `scripts/init/Initialize-DscNode.psd1`, the `Import-DscResource` lines of `CfgAppPdc.ps1`
    and the wiki list of required modules; the compilation tests follow the new resource types. The replacements are
    only validated by compilation, not by an apply on a node.
  - Left unchanged on purpose: `SYSTEM_DnsServerAddress_SetDNS`, `ConfigureEdgePolicies`,
    `PullServer_WcfMaxMessageSize`, `SWMInstallServiceFabric` and the SWM / Central Administration scripts.

- Make the reboot handling of the PDC easier to tune and to diagnose (#101)
  - `CfgAppPdc.psd1` has a new optional block `NonNodeData.ADS.PendingReboot` (`SkipPendingFileRename`,
    `SkipWindowsUpdate`) that sets which reboot sources the `PendingReboot` resource
    `RebootOnSignalFromCreateADForest` ignores. The defaults keep the previous behaviour
    (`PendingFileRenameOperations` ignored, Windows Update honoured), so an existing `.psd1` compiles the same MOF.
    `SkipWindowsUpdate = $true` is for a PDC patched by the platform (Azure automatic patching).
  - `wiki/Usage.md` documents the first-run reboot of the PDC (manual with the default LCM), how to check that the compiled MOF is current,
    and how to find which reboot source triggered before restarting; `wiki/Configuration.md` documents the block.
  - `tests/CfgAppPdc.Compile.Tests.ps1` checks the generated `PendingReboot` settings: set, block omitted, each key omitted.

### Added

- Update path for the SharePoint Workflow Manager Client MSI (#116)
  - The MSI `ProductId` changes with every client version, so `MsiPackage` could not update an installed client.
    Following the update procedure Microsoft documents (uninstall the old client, then install the new one), the new
    optional `NonNodeData.SharePoint.Workflow.ClientPreviousProductIds` (`CfgAppSps`) and
    `NonNodeData.SWM.WorkflowClient.PreviousProductIds` (`CfgAppSwm`) list the `ProductId` of the client versions to
    remove: each is uninstalled (`MsiPackage`, `Ensure = 'Absent'`) before the new client is installed. Existing
    configurations are unaffected (the setting is optional); the compilation fails when an entry is not a `{GUID}` or
    equals the new `ProductId`.
  - New wiki procedure "Updating the SharePoint Workflow Manager Client" in Usage. The SWM server update and the
    `Upgrade Workflow Manager Farm` step remain manual, and the procedure has not been verified on a real farm.
  - `tests/CfgAppSps.Compile.Tests.ps1` and `tests/CfgAppSwm.Compile.Tests.ps1` check the uninstall resources and their
    order, and two invalid entries.

- Add Pester tests for the scripts of `scripts/init` in the CI (#146)
  - New `tests/InitScripts.Tests.ps1`, run on any platform: the five scripts parse, carry their help, keep their
    parameters and their elevation requirement; the manifests load and declare the keys their script reads; every
    `Import-DscResource` module version of the `Cfg*.ps1` scripts must be installed at the same version by
    `Initialize-DscNode.psd1` (and no module of the manifest is unused); the certificate, the share and the data drive of
    the manifests agree with `Initialize-DscEncryption.ps1` and the shipped `Cfg*.psd1`;
    `Initialize-SoftwarePackages.psd1` is complete and downloads the files the shipped configurations expect;
    `Invoke-SPSDownload` is checked with the transfers mocked (BITS, then `Invoke-WebRequest` as a fallback).
  - New `tests/InitScripts.Windows.Tests.ps1`, run on an elevated Windows PowerShell 5.1 session (the CI runner, where it
    cannot be skipped silently): `Initialize-DscEncryption.ps1` creates the certificate, exports the `.cer` / `.pfx` and
    patches a throw-away copy of the `Cfg*.psd1` (first run, reuse, `-NoPatch`, `-Force`); the other scripts are run up to
    their first checks (missing manifest or configuration, nothing to do, unknown disk with `-WhatIf`).

- Add Pester tests for the compliance dashboard `scripts/dashboard/SPSDscDashboard.ps1` in the CI (#147)
  - New `tests/SPSDscDashboard.Tests.ps1`, run by the `test` and `test-ps51` jobs and on any platform: it loads the
    functions of the script from its syntax tree (the script runs its action when executed) and checks the
    helpers, the compliance of a node (Unresponsive, Compliant, NonCompliant, Failed, Stale, latest and in-progress
    reports), the generated HTML (counts, order, self-contained, encoded node names / errors / heading), the
    reading of the node manifest with the pull server mocked, the consistency between `SPSDscDashboard.psd1` and the
    keys the script reads, and the script itself on `samples/mock-data.json` (HTML file as UTF-8 with BOM, settings
    validation and error messages, `Install -WhatIf` and `Uninstall` on the elevated CI runner).

- Include an offline HTML version of the wiki in the release archive (#139)
  - The release workflow now converts `wiki/*.md` to standalone HTML with `pandoc` and ships the result in
    `scripts/docs/` inside `SPSConfigKit-<tag>.zip`, so the documentation matching the version can be read on a
    machine without Internet access (typical for SharePoint farms). Open `scripts/docs/index.html`.
  - The pages inline their CSS and use no CDN, JavaScript or web font. The wiki links are rewritten to the HTML files,
    `Home` becomes `index.html`, and `_Sidebar.md` becomes the navigation menu of every page.
  - `.github/scripts/build-offline-docs.sh` builds the pages and `.github/scripts/check-offline-docs.py` fails on a
    missing page, a broken internal link or anchor, or a resource that needs the network. The release workflow runs
    both, and the new `SPSConfigKit CI Docs` workflow runs them on pull requests that change `wiki/`.
  - New `scripts/README.md` points to `docs/index.html`.
- Check that `CfgAppSps` refuses an invalid configuration in the CI, last step (#141)
  - `tests/CfgAppSps.Compile.Tests.ps1` now compiles seventeen invalid variants of the shipped `CfgAppSps.psd1` and
    checks that each one stops with a message naming the offending setting and leaves no node MOF: unknown SQL
    encryption level, `Mandatory` / `Strict` without a certificate host name, an Office Online Server node
    missing from `OOS.AllServers`, Workflow enabled with a missing setting or an `http` host URI without
    `AllowOAuthHttp`, HTTPS Central Administration or SQL trust without their ADC certificate, a user profile sync
    account that is not in the `DOMAIN\user` form, the My Site limits and URL checks, and credentials without the
    document encryption certificate. A missing configuration or secrets file is checked too. With this step the
    compilation test of `CfgAppSps` is complete.

- Compile the configuration variants of `CfgAppSps` in the CI, second step (#136)
  - `tests/CfgAppSps.Compile.Tests.ps1` now also compiles four variants of the shipped `CfgAppSps.psd1` and checks
    their MOF: the two-server farm (the master as `ApplicationWithSearch` carrying the search topology, no wait for
    secondary search nodes, guard of #52 and #54), the Workflow Manager enabled (client on every SharePoint node,
    the master waiting for the SWM server and the other clients before `SPWorkflowService`, #112), the SQL
    connection encryption `Mandatory` with its certificate host name, and the optional blocks (Central
    Administration over HTTP, no My Site, no Office Online Server, Edge allowlist). The last step, the compilation
    failures on an invalid configuration, has its own pull request.

- Add a compilation test for `CfgAppSps` in the CI, first step: the shipped farm (#134)
  - New `tests/CfgAppSps.Compile.Tests.ps1`: it compiles `CfgAppSps.ps1` with the shipped `CfgAppSps.psd1`
    (master, web front end, search and Office Online Server nodes), throw-away certificates and dummy secrets
    built from `Secrets.sample.psd1` (every entry kept, a random password each, no real secret), then checks one
    MOF per node: the resources of each role, the farm created on the master only and joined by the other nodes
    after their `WaitForAll`, the search topology on the search node only, the Office Online Server farm, the
    farm settings (role, Central Administration over HTTPS, encryption level), the distributed cache provisioning
    (#75), the `DependsOn` chains, the certificate thumbprints and stores, credentials encrypted, no clear-text
    password.
    `tests/CompileTestHelpers.ps1` can now build the dummy secrets from a template. The two next steps (the
    configuration variants, then the compilation failures on an invalid configuration) have their own pull request.

- Add a compilation test for `CfgAppPdc` in the CI (#129)
  - New `tests/CfgAppPdc.Compile.Tests.ps1`, same approach and shared helpers as the other compilation tests
    (dummy secrets and throw-away certificates, no real secret): it compiles `CfgAppPdc.ps1` with the shipped
    defaults, with `ApplyEdgePolicies` disabled (the organizational units and accounts must still be created,
    guard of #88) and with `IsADCServer` disabled, then checks the MOF: expected resources, `DependsOn` (forest,
    readiness wait, then everything that needs the domain), credential containers not provisioned as AD users,
    certificate paths derived from the share root, credentials encrypted, no clear-text password.
    `tests/CompileTestHelpers.ps1` now also writes credential containers (`IsAdAccount = $false`) and users in
    the dummy secrets. The `compile` job installs the Active Directory modules through the existing discovery.

- Add a compilation test for `CfgAppPull` in the CI (#127)
  - New `tests/CfgAppPull.Compile.Tests.ps1`, same approach and shared helpers as `CfgAppSql` and `CfgAppSwm`
    (dummy secrets and throw-away certificates, no real secret): it compiles `CfgAppPull.ps1`, then checks the MOF:
    expected resources, `DependsOn` (features before the pull service, its settings after it), the pull
    certificate thumbprint in the PFX import and the HTTPS endpoint, the `SoftwarePackagesShare` read access
    (default and overridden `ReadAccess`), credentials encrypted, no clear-text password. The `compile` job picks
    the new test up without any workflow change.

- Add a compilation test for `CfgAppSwm` in the CI (#125)
  - New `tests/CfgAppSwm.Compile.Tests.ps1`, same approach as `CfgAppSql` (dummy secrets and throw-away
    certificates in a temporary folder, no real secret): it compiles `CfgAppSwm.ps1` with and without
    `NonNodeData.SWM.SslCertificateName`, then checks the MOF: expected resources, `DependsOn` in installation
    order, the SSL certificate resources present only when the certificate is configured, the completion
    marker `[Log]MIDDLEWARE_SWM_Completed` read by `CfgAppSps`, every credential and the farm secrets
    encrypted, no clear-text password.
  - The helpers shared by the compilation tests move to `tests/CompileTestHelpers.ps1` (the `CfgAppSql`
    test uses them, same checks). The `compile` job now runs every `tests/*.Compile.Tests.ps1` and installs
    the DSC modules read from the `Import-DscResource` lines of the scripts they compile: adding a script
    needs no workflow change. The wiki describes both tests.

- Add a CI workflow that runs the Pester tests and compiles `CfgAppSql` on pull requests (#121)
  - New `.github/workflows/pester.yml` (pull requests on `main` touching `scripts/**` or `tests/**`, Windows
    runner, Pester 5.3+, results published as a check run and an artifact), same model as the other luigilink
    projects: a `test` job (PowerShell 7), a `test-ps51` job (Windows PowerShell 5.1, the production engine
    of the DSC scripts) and a `compile` job. The `test` jobs run the parameterless suites, then
    `Invoke-ConfigDataTest.ps1` on `CfgAppSql.psd1` with the sample secrets. PSScriptAnalyzer is left for later.
  - New `tests/CfgAppSql.Compile.Tests.ps1`: compiles `CfgAppSql.ps1` with the pinned DSC modules (read from its
    `Import-DscResource` lines), dummy secrets and throw-away certificates in a temporary folder (no real secret,
    `scripts/Secrets.psd1` is never read), then checks the MOF: expected resources and `DependsOn`,
    `MIDDLEWARE_SqlMaintenanceSchedules` present only when `InstallMaintenanceSolution` is `$true` and
    `Schedules` is not empty, every credential encrypted and no clear-text password. The suite skips itself
    outside an elevated Windows PowerShell 5.1 with the DSC modules installed. The other `Cfg*` scripts will
    follow.
  - Not run on a Windows machine before the first CI run of the pull request: the compilation is validated by
    that run.

- Create the SQL Agent schedules of the Maintenance Solution jobs in `CfgAppSql`, create-only and opt-in (#119)
  - New optional `NonNodeData.SQL.MaintenanceSolution.Schedules` list (empty by default: the jobs stay
    unscheduled, nothing changes). Each entry has a `Name`, `FreqType` (4 daily, 8 weekly), `FreqInterval`,
    `StartTime` (HHMMSS), optional `SubdayType` / `SubdayInterval` / `EndTime`, and the `Jobs` to attach. When the
    list is not empty, a `SqlScript` resource (`MIDDLEWARE_SqlMaintenanceSchedules`, after the installation of the
    Maintenance Solution) creates a schedule only if no schedule of that name exists in `msdb`, then attaches it to
    the listed jobs if not already attached. It never modifies an existing schedule, and its Test ignores the
    time and days: a change made by a DBA stays in place and is not reported as drift. A job missing from `msdb`
    is skipped. The compilation fails on an invalid entry.
  - `CfgAppSql.psd1` carries a commented "lab VMs shut down at 20:00" profile. The configuration test checks
    the list (required fields, frequency values, jobs created by the Maintenance Solution, unique names), with
    synthetic cases for the sub-day frequency. `scripts/sql/README.md` and the wiki describe the option.
  - Not applied to a live SQL Server yet: to be validated on the lab before the release.

### Changed

- Move the Pester tests from `scripts/test` to a root `tests` folder (#121)
  - `scripts/` is zipped by the release workflow and the tests must not ship in the release package, as in the
    other luigilink projects. The commands become `.\tests\Invoke-ConfigDataTest.ps1` and
    `.\tests\Invoke-MofEncryptionTest.ps1`; the README, the wiki and the script comments are updated.
    The history below keeps the old `scripts/test` paths.

- Add a `.gitattributes` for line endings and encoding (#123)
  - Same policy as the other luigilink projects: LF by default, CRLF checkout for `*.ps1` / `*.psm1` / `*.psd1`
    (stored as UTF-8 with BOM, required by Windows PowerShell 5.1), LF for YAML, Markdown and JSON. The checkout
    no longer depends on each contributor's `core.autocrlf`. `CfgAppPull.ps1` and `CfgAppPull.psd1`, the only two
    files committed with CRLF, are renormalized: only their line endings change, not their content.

- Lighten `RELEASE-NOTES.md` in the release process and rely on `CHANGELOG.md` (#149)
  - Step 2 of `wiki/Release-Process.md` no longer asks to copy the released `CHANGELOG.md` section into
    `RELEASE-NOTES.md`, which is the body of the GitHub Release. It keeps a short summary, any upgrade note that
    needs attention and the `## Changelog` pointer, and `CHANGELOG.md` stays the single source of truth.
    The pointer must be an absolute URL, ideally pinned to the release tag, because a relative link does not
    resolve from a GitHub Release body. The introduction of the page is updated accordingly. Documentation only:
    the release workflow and the rest of the process are unchanged.

### Fixed

- Report the number of reports of a node in the dashboard with Windows PowerShell 5.1 (#147)
  - `ConvertTo-NodeCompliance` in `SPSDscDashboard.ps1` read `.Count` on a single report object, which Windows
    PowerShell 5.1 does not support: `ReportCount` was empty for a node with exactly one report. The report list is
    now counted as an array. Found by the new dashboard tests, the rendered HTML does not show this value.

- Compile the `Cfg*.ps1` configurations on a machine that does not have the drives of the target node (#132)
  - `CfgAppSql`, `CfgAppSwm`, `CfgAppPull` and `CfgAppSps` built the paths of the target node (`<Data drive>\SoftwarePackages`,
    log folders, installer paths, generated SQL files, share folder) with `Join-Path`, which throws
    `Cannot find drive` when the drive letter of the `NonNodeData.Disks` does not exist where the MOF is compiled
    (a workstation or a build agent without `F:` / `G:`). These paths are only strings written into the MOF: they are
    now built by a small string-only `Join-NodePath` function, and the generated MOF is unchanged.
  - The compilation tests keep the shipped drive letters (only the pull server test still uses the system drive, because
    it reads the certificate from the Data drive while compiling) and now check that data paths are on `F:` and log
    paths on `G:`.

- Make the Edge policy GPO of `CfgAppPdc` wait for the domain controller (#131)
  - `ConfigureEdgePolicies` (`Get-ADDomain`, `New-GPO`, `New-GPLink`) had no dependency, so DSC could run it
    before the domain was ready after the forest promotion and fail on the first apply. It now depends on
    `[WaitForADDomain]WaitForDCReady` like the other domain-dependent resources, and the compilation test of
    `CfgAppPdc` asserts it. Compiled in CI only: to be applied on the lab before the release.

- Fix the `SearchTopology` static test that failed on every run (#121)
  - The guard counted every `SPServerRole -in @('Search', 'ApplicationWithSearch')` line of `CfgAppSps.ps1`
    (8, including the search master and the other search nodes filters) instead of the six `SPSearchTopology`
    components. It now matches only those six lines. Test only: `CfgAppSps.ps1` is unchanged.

## [1.10.0] - 2026-11-26

### Added

- Run the SWM server in pull mode and document the deployment (#114)
  - The SWM server, developed in push mode, now runs in pull mode like the other nodes: modules already
    published on the pull server, `SWM1.mof` and its checksum published, LCM registered with `CfgLcmPull.ps1`.
    The 41 resources of the MOF were tested in the desired state beforehand, the first pull reported 41
    resources in state and 0 drifted, and the compliance dashboard shows the node as compliant. The wiki
    describes the pull deployment of `CfgAppSwm` (the push procedure stays for debugging) and no longer
    calls it a work in progress. Documentation only. The wait of the SharePoint master on the SWM marker
    (#112), now between two pull-mode nodes, was validated afterwards on the lab (see #112).

- Install the SharePoint Workflow Manager Client and register the Workflow Manager farm in `CfgAppSps` (#112)
  - New optional `NonNodeData.SharePoint.Workflow` block (`Enabled = $false` by default: nothing changes
    unless it is enabled). When enabled, every SharePoint server installs the SharePoint Workflow Manager
    Client (copied from `<SourcePath>\SWM\BIN`, `MsiPackage`), and the SharePoint master registers the farm of
    the SWM server with `SPWorkflowService` for the given site collection. It waits for
    `[Log]MIDDLEWARE_SWM_Completed` of the SWM server and for the client installation of the other SharePoint
    servers, in a `Node` block declared last so the wait delays nothing else. The compilation fails when a
    setting is missing or when an `http` `HostUri` has no `AllowOAuthHttp`. The configuration test checks
    the block. Compiled on the lab server with the feature disabled (no Workflow resource in any MOF) and
    enabled (client on the three SharePoint servers, registration and waits on the master only), then applied on
    the lab farm in pull mode: the client is installed on the SharePoint servers, both waits passed,
    `SPWorkflowService` registered the farm, the Workflow Service Application Proxy exists and the Workflow
    Service status page reports "Workflow is Connected". No SharePoint 2013 workflow was run end to end yet.
    Updating the client package is not handled yet (#116).

- Use the lab CA certificate on the Workflow Manager endpoint in `CfgAppSwm` (#110)
  - `CfgAppSwm` imports `SharePointWorkflowCert` into `LocalMachine\My` (`PfxImport`, PFX password from the
    `Secrets.psd1` entry of the same name) and sets it as the SSL certificate of the Workflow Manager farm
    (`Set-WFCertificate -SslCertificateThumbprint -EncryptionCertificateThumbprint`, then `Update-WFHost`, as
    the cmdlet help requires; the SSL thumbprint alone is refused when the farm uses generated certificates).
    The thumbprint is read with the `Get-CertThumbprint` function of `CfgAppSps`. Once the certificate is in use, its
    private key gives no access to the administrators, so `Get-WFFarm` failed with *Keyset does not exist*:
    a `Script` run as `SYSTEM` grants them Read on the key, and the farm existence test connects to the
    database instead of calling `Get-WFFarm`.
    It is opt-in through the new `NonNodeData.SWM.SslCertificateName` (with an `NonNodeData.ADC.certificates`
    entry): without it the farm keeps its auto-generated certificate. The Service Bus certificates stay
    auto-generated. The `ADC`, `SQLAlias` and `IIS` blocks of `CfgAppSwm.psd1` follow the order and the
    layout of `CfgAppSps.psd1`. Compiled and applied on the lab SWM server.

- Create the Service Bus and Workflow Manager farms in `CfgAppSwm`, with secrets encrypted for the DSC certificate (#108)
  - `CfgAppSwm` also removes the default IIS application pools, as `CfgAppSps` and the Office Online Server
    block do. They have no application on the lab server, and SPWFM creates its own pool.
  - `CfgAppSwm` now creates the Service Bus farm (`New-SBFarm`) and adds the SWM server to it
    (`Add-SBHost`), as the setup account, with auto-generated certificates (the lab CA certificate is
    a later step). The farms reach SQL through a SQL client alias (`SqlAlias` resource, as `CfgAppSps`
    does), declared in the `NonNodeData.SQLAlias` entry named `WORKFLOW` (alias, server, instance, port). `NonNodeData.SWM`
    also gains `ServiceBus.FarmDatabase` and `EnableFirewallRules` (the farm cmdlets create the firewall rules; the ports are read on the created
    farm). The run-as password and the new `SWMCertKey` secret (certificate auto-generation key, new
    entry in `Secrets.sample.psd1`) are encrypted at compile time with the DSC encryption certificate and
    decrypted by the `Script` resources, because a `Script` resource writes the values it uses in clear
    text in the MOF. The script fails fast when the secrets or the DSC certificate are missing. Compiled
    on the lab SWM server with fake secrets (no secret in clear text in the MOF). The Service Bus farm was
    applied on the lab (farm and host completed, services running as the run-as account, firewall rules
    created by `Add-SBHost`). The Service Bus namespace (`WorkflowDefaultNamespace`), `New-WFFarm` and
    `Add-WFHost` are compiled; the first apply of `Add-WFHost` failed because the cmdlet prompts for the mandatory
    `-CertificateAutoGenerationKey` (not listed by `Get-Command`), which is now passed. The second one failed
    with a 401 *Manage* error from Service Bus: the setup account that runs `Add-WFHost` was not a manager
    of the namespace, so it is added (`Set-SBNamespace` on an existing namespace), and the host tests wait
    for `HostConfigurationState = Completed`. A `Log`
    `MIDDLEWARE_SWM_Completed` marks the end.

- Install Service Fabric, the SharePoint Workflow Manager Client and SharePoint Workflow Manager in `CfgAppSwm` (#106)
  - `CfgAppSwm` now installs, in the order the installers require, the Azure Service Fabric Runtime
    (`/accepteula`, 9.1.1583.9590 or higher as documented by Microsoft Learn; guarded `Script`
    resource, a restart request is passed on to the LCM), the SharePoint Workflow Manager Client (a
    launch condition of the SPWFM installer) and SharePoint Workflow Manager (`MsiPackage`). The file
    names, the MSI product codes and the minimum Service Fabric version are declared in
    `NonNodeData.SWM`, and the installation logs go to the logs drive. The script fails fast, listing
    the missing keys, when the `.psd1` predates these settings. Compiled and applied on the lab SWM server.

- Install the IIS prerequisites, stage the installers and open the firewall in `CfgAppSwm` (#104)
  - `CfgAppSwm` now installs the IIS features documented for SharePoint Workflow Manager (Web
    Server, Windows Authentication, .NET Extensibility 4.7, ASP.NET 4.7) plus the IIS management
    tools, removes the Default Web Site (port 443) and moves
    the IIS and HTTPERR logs to the logs drive. It copies `<SourcePath>\SWM` to
    `<Drives.Data>\SoftwarePackages\SWM` (no SWM-specific path setting) and opens an inbound
    firewall rule on the Workflow Management HTTPS port, set by the new `NonNodeData.SWM.HttpsPort`
    (default 12290, the port documented by Microsoft Learn). The Service Bus and Service Fabric ports
    are not documented for SharePoint Workflow Manager and are not opened yet. Compiled and applied on the lab
    SWM server.

- Add the `CfgAppSwm` DSC skeleton for the SharePoint Workflow Manager (SWM) server (#102)
  - New `scripts/swm/` folder with `CfgAppSwm.ps1` and `CfgAppSwm.psd1`, modelled on `CfgAppSql`:
    same entry points (`-inputFile`, `-secretsFile`, `-OutputPath`), the Local Configuration Manager
    block and the hardening shared by every node, and, for a node carrying the new `IsSWMServer` role
    flag, a `Group` adding its `LocalAdmins` (the setup account and `svcswm`) to the local
    Administrators. The script fails fast when no node carries `IsSWMServer`. The data disks are
    left to `Initialize-DscDisks.ps1`, as for the other nodes (`NonNodeData.ManageDisks` is its switch). This is only the skeleton: the
    IIS / Service Fabric / SharePoint Workflow Manager installation, the endpoint certificate, the
    farm creation and the SharePoint registration are added in later steps, and the configuration
    is applied in push mode while it is developed. Compiled on the lab SWM server; applied with the later steps.

- Issue a `SharePointWorkflowCert` certificate and publish a DNS name for the SWM endpoint (#99)
  - The SharePoint Workflow Manager (SWM) farm is meant to be served over HTTPS on port 443 with a
    certificate from the lab CA rather than the self-generated one on port 12290. `CfgAppPdc.psd1`
    gains an `ADC.certificates` entry `SharePointWorkflowCert` (subject
    `sharepoint-workflow.contoso.com`, SAN also covering `swm1.contoso.com`) and a
    `sharepoint-workflow` DNS record pointing to the SWM server, and `Secrets.sample.psd1` gains the
    matching `SharePointWorkflowCert` entry (the PFX password). No logic change: the generic loop in
    `CfgAppPdc` already requests, exports and publishes every certificate of the list. **Port 443 is
    not confirmed by Microsoft documentation** (no restriction was found, but the SWM cmdlet
    reference could not be retrieved) and is to be confirmed on an SWM server; the certificate
    requirements also come from an unverified third-party source. Importing the certificate on the
    SWM server, creating the farm and registering it in SharePoint are follow-up work. Add a
    `SharePointWorkflowCert` entry to your own `Secrets.psd1` before running `CfgAppPdc`.

- Stage the SharePoint Workflow Manager (SWM) installers on the SoftwarePackages share (#97)
  - `Initialize-SoftwarePackages.psd1` gains three plain downloads (no change to the script): the
    SharePoint Workflow Manager (`sharepointworkflowmanager.msi`) and its client
    (`sharepointworkflowmanagerclient_x64.msi`) from the Microsoft Download Center, and the Azure
    Service Fabric runtime `9.1.1583.9590`, the minimum version SWM supports. They land under a new
    `SWM\BIN` folder (`SWM\BIN\ServiceFabric` for the runtime), next to `SPS`, `SQL` and `OOS`. The
    `SWM` name is used rather than `WFM`: the legacy Microsoft Workflow Manager is no longer installable
    and its support ended on 14 July 2026. This only stages the binaries: the SWM node role, the IIS /
    Service Fabric / SWM installation, the farm creation and the SharePoint registration are follow-up
    work. The folder layout is a first choice that may still change when the DSC consuming it is written.

- Add the `SWM` (SharePoint Workflow Manager) service account to the sample Secrets (#95)
  - `Secrets.sample.psd1` gains an `SWM` service account (`CONTOSO\svcswm`), created by the existing
    `ADUser` loop in `CfgAppPdc` on the lab domain controller. It is the account the SharePoint
    Workflow Manager farm will run as, and is optional: it is only needed when an SWM server is
    deployed. The account is introduced on its own — the SWM server installation, the farm creation
    and the SharePoint registration are follow-up work. The name is `SWM` (SharePoint Workflow
    Manager), not `WFM`: the legacy Microsoft Workflow Manager is no longer installable and its
    support ended on 14 July 2026.

- Ship sample modern team and communication sites with dedicated content databases (#93)
  - The sample `CfgAppSps.psd1` now declares five representative content site collections under the
    `SharePoint` web application in addition to the infrastructure sites, so a freshly built farm has
    usable matter to browse alongside the personal sites: two modern team sites (`STS#3`)
    `ProjectManagement` and `SalesTeam`, and three communication sites (`SITEPAGEPUBLISHING#0`)
    `HumanResources`, `ITServices` and `Communications`. Each site collection gets its own content
    database (one-to-one, `MaximumSiteCount = 1`), matching the existing kit convention. This is
    sample ConfigurationData only — the existing `CfgAppSps` loop already provisions an
    `SPContentDatabase` and `SPSite` per `Sites` entry, so no logic changed. Remove or adjust the
    entries for your own farm.
    `ConfigData.Tests.ps1` now also checks that every site has a template and a content database
    and that site `Name`, `Url` and `ContentDatabase` values are unique, since a duplicate would break
    the DSC compilation.

### Fixed

- Make the non-master SharePoint servers join the farm only once the master has created it (#74)
  - `PROCESS_SPSWaitForWebApp` was declared on the non-master nodes but no resource depended on it, so the
    join did not wait for the master. Wiring it to `[Log]APPLICATION_SPSMaster_Completed` would have created a
    deadlock with the search master's wait on the other search nodes (#73): that marker is the last of the
    master configuration and needs the join to finish. The master now emits an early
    `[Log]APPLICATION_SPSFarmCreated_Completed` right after `SPFarm APPLICATION_SpsCreateSPFarm`, and the wait,
    renamed `PROCESS_SpsWaitForFarmCreated`, is on that marker and in the `DependsOn` of both
    `APPLICATION_SpsJoinSPFarm` variants. Compiled on the lab with the lab `.psd1`: the only differences with
    the published MOFs are the new `Log` on APP1 and, on APP2, WFE1 and WFE2, the renamed wait and the join
    dependency (no other resource changes). Applied on the lab farm in pull mode: APP1 completed with 150
    resources in state, APP2 with 74, and WFE1 and WFE2 pulled the new MOF on their own with 74 in state; the
    permanent `PROCESS_SPSWaitForWebApp` drift (73 in state, 1 drifted at every consistency check) is gone. A
    clean bring-up of new nodes was not tested. On an existing farm, let the master apply the new MOF first:
    the other nodes wait for the new marker until then.

## [1.9.0] - 2026-10-05

### Added

- Provision My Sites (personal sites) and their storage for AD-imported users (#90)
  - Once users are imported (#84/#86), `CfgAppSps` can provision the My Site infrastructure from an
    optional `Services.MySite` block in the `.psd1`. It emits an `SPQuotaTemplate` for personal
    sites and a set of dedicated `SPContentDatabase` resources sized from the expected user base:
    `NumberOfDatabases = max( ceil(UserCount * QuotaMaxMB / MaxDBSizeMB), ceil(UserCount /
    MaximumSiteCount) )`, with
    `MaximumSiteCount`/`WarningSiteCount` per database derived from the quota so no database exceeds
    the Microsoft-supported content-database size. `UserCount`, `QuotaMaxMB`, `QuotaWarningMB` and
    `MaxDBSizeGB` drive the auto-calculation; `NumberOfDatabases`, `MaximumSiteCount` and
    `WarningSiteCount` can be set explicitly to override it. The whole block is emitted only when
    `Services.MySite` is present, so farms without My Sites are unaffected. A companion
    `Invoke-MySiteProvisioning.ps1` script enumerates User Profile Service profiles, skips service
    accounts, creates each personal site and applies the quota template (supports `-WhatIf`).

- Add the User Profile AD Import synchronization connection (#86)
  - With the sync account in place (#84), `CfgAppSps` now declares a native
    `SPUserProfileSyncConnection` so the User Profile Service actually imports users from Active
    Directory. It reads an optional `Services.UserProfile.SyncConnection` block from the `.psd1`
    (`Forest`, `SyncAccount`, `IncludedOUs`), resolves the import credential from the named Secrets
    account (the same `Get-Variable` pattern used for certificate passwords), and sets
    `ConnectionType = 'ActiveDirectory'`. The whole resource is emitted only when the
    `SyncConnection` block is present, so farms that don't use AD Import are unaffected. No
    `SPUserProfileSyncService` is added — that is for legacy FIM/MIM sync, not AD Import
    (`NoILMUsed = $true` stays). Because the kit targets SharePoint Subscription Edition, where the
    resource forces the connection name to the forest with dots as dashes and does not reconcile an
    excluded-OU list, the connection name is derived from `Forest` (not exposed) and `ExcludedOUs`
    is not exposed — the import scope is defined by `IncludedOUs`.

- Provision the User Profile AD Import sync account on the lab domain controller (#84)
  - User Profile AD Import needs a sync account that holds the **Replicate Directory Changes**
    permission on the domain. `Secrets.sample.psd1` gains an `ADSYNC` service account
    (`CONTOSO\svcspsync`), created by the existing `ADUser` loop, and `CfgAppPdc` grants it the
    `DS-Replication-Get-Changes` extended right on the domain root via the native
    `ADObjectPermissionEntry` resource (idempotent, least privilege — not the `-All` variant). The
    grant is emitted only when an `ADSYNC` entry exists in `Secrets.psd1`, and lives inside the
    `IsADSServer` block, so it runs only on the lab domain controller. Real farms rely on the
    customer-provided sync account instead; this is a lab convenience.

### Fixed

- PDC no longer reports a pending reboot on every run because of unrelated file renames (#88)
  - The `RebootOnSignalFromCreateADForest` `PendingReboot` resource reacts to any reboot source,
    so `PendingFileRenameOperations` queued by Microsoft EdgeUpdate (cleaning up an old updater
    version folder on next boot) flagged a pending reboot on every consistency check, even though
    it is unrelated to the AD DS promotion the resource is meant to handle. `SkipPendingFileRename`
    is now set so only the genuine post-promotion reboot (surfaced via Component-Based Servicing)
    triggers the resource.

## [1.8.0] - 2026-09-30

### Added

- Dashboard header now shows the SPSConfigKit version, and the per-node table shows the last
  check type (#80)
  - The old per-node `Version` column only ever showed the DSC document's
    `MinimumCompatibleVersion` (`2.0.0`), which is constant across the farm and carries no useful
    signal. It is replaced by a **Last check** column showing the type of the node's latest report
    (`Consistency` / `Initial` / …), which actually varies per node and makes the stale-report
    detection below self-explanatory. The kit version is now shown once in the dashboard header,
    read from the new `KitVersion` setting in `SPSDscDashboard.psd1` (bump it at release time).

- Central Administration can be served over HTTPS on a vanity URL (#63)
  - New `NonNodeData.SharePoint.CentralAdministrationUrl`: when set to an HTTPS URL (e.g.
    `https://sharepoint-admin.contoso.com`), `CfgAppSps` provisions Central Administration over
    SSL on that host instead of `http://<node>:<port>`. `CfgAppPdc` issues a new
    `SharePointAdminCert` certificate (SAN `sharepoint-admin.contoso.com`) and publishes a
    matching DNS record. On SharePoint Subscription Edition the certificate is bound through
    SharePoint Certificate Management (never a manual IIS binding): `SPFarm` provisions the
    Central Admin HTTPS binding and host header, the `SPCertificate` loop imports
    `SharePointAdminCert` into the SharePoint certificate store (`EndEntity`) after the farm
    exists, and a new `Script` resource then binds that managed certificate to the Central Admin
    Default zone (`Get-SPCertificate` → `Set-SPWebApplication -Certificate
    -UseServerNameIndication`), mirroring how `SPWebApplicationExtension` binds certificates on
    SPSE. The Central Admin outgoing-email settings are pointed at the HTTPS URL. The sample now
    defaults Central Admin to `https://sharepoint-admin.contoso.com` on port 443, with a
    `SharePointAdminCert` entry added to `Secrets.sample.psd1`. Leave `CentralAdministrationUrl`
    empty to keep Central Admin on plain HTTP. The binding `Script` retries for up to 5 minutes
    (verifying the binding actually carries the certificate) because right after the
    `SPCertificate` import the certificate can briefly not be bindable yet — this avoids a
    transient failure that would otherwise self-heal only on the next pull. Both the `Test` and
    `Set` scripts guard against certificate-less bindings (a binding whose `Certificate` is
    `$null` before the cert is bound): the thumbprint comparison is skipped instead of
    dereferencing a missing property, so `Test` never throws `PropertyNotFoundException` — which
    would otherwise abort the entire configuration run rather than just failing one resource.
- The domain GPO now pushes the Edge `AuthServerAllowlist` policy (#57)
  - `CfgAppPdc` already provisions an `Edge_browser` GPO (linked to the domain) from
    `NonNodeData.EdgePolicies`. An `AuthServerAllowlist` entry is added to that list so the GPO
    enables seamless Integrated Windows Auth (Kerberos/NTLM SSO) from Edge to the intranet on
    **every** domain-joined server, including the SharePoint nodes. This is the GPO-managed
    counterpart to the opt-in `SharePoint.EdgeAuthAllowlist` from #55: with the GPO in place,
    farms leave that key disabled and let the domain policy own it. Sample value `*.contoso.com`
    (adjust to your domain); sample `.psd1` only — the GPO mechanism already existed.

### Changed

- Bumped `SharePointDsc` from 5.7.0 to 5.7.1 (#67)
  - Patch release (no breaking changes): `SPInstallPrereqs` now reboots and retries when a
    prerequisite installer fails to download, and a random `MSFT_SPFarm` event-log error on
    Windows Server 2025 is fixed. Updated the pinned version in `Initialize-DscNode.psd1`, the
    `Import-DscResource` in `CfgAppSps.ps1`, and the dashboard sample mock data.
- `Secrets.psd1` now ships as a tracked `.sample` template with the real file git-ignored (#59)
  - The service-account credentials file used to be tracked directly, which risked committing
    real farm passwords (and a `git checkout` could revert a locally-filled copy back to
    placeholders). Following the repo's existing `.sample.psd1` convention
    (`CfgLcmPull.DomainDefaults`), only `scripts/Secrets.sample.psd1` (placeholder passwords) is
    now tracked; the real `scripts/Secrets.psd1` is git-ignored. Copy the sample once
    (`Copy-Item scripts/Secrets.sample.psd1 scripts/Secrets.psd1`) and fill in your passwords —
    the `Cfg*.ps1`, init, pull and test scripts still default to `scripts/Secrets.psd1` and
    already error clearly when it is missing. Documented in the README and wiki.
- Polished the README and wiki documentation (#61)
  - Enriched the README badge row (latest release/version, license, last commit) and lightened
    the README by moving already-duplicated content to the wiki: the verbose Requirements/WMF
    block and the full DSC-modules list (the Getting-Started page has a pinned-version table),
    and condensed the credential-encryption section to the key statement plus a link (the
    Securing-Credentials page has the full walkthrough). Added a `_Sidebar.md` wiki navigation
    and a `Release-Process.md` page (tag-based release model), and refreshed the `Home` page
    list. Documentation only.

### Removed

- Removed the redundant Chocolatey install logic from `Initialize-SoftwarePackages.ps1` (#65)
  - `Initialize-SoftwarePackages.ps1` (run once on the file-share host to stage/download the
    SharePoint/SQL/OOS binaries) carried a Chocolatey bootstrap + `choco install` block that
    duplicated the logic already owned by `Initialize-DscNode.ps1` (the node-bootstrap script).
    The block was in fact dead code: `Initialize-SoftwarePackages.psd1` never defined a
    `Chocolatey` section, so `$configurationData.Chocolatey.Ensure` was always `$null` and the
    step never ran. Chocolatey is now solely the responsibility of `Initialize-DscNode.ps1`.
    The comment-based help and the outbound-internet check messaging were updated to drop the
    Chocolatey wording (the internet check itself stays — it still gates the downloads).

### Fixed

- Dashboard no longer renders a resource-less report as Compliant (#80)
  - A node whose latest report carried no resources — a `Get-Action` / `Initial` report, or a run
    whose oversized `StatusData` never posted — was shown as a green `Compliant 0/0`. The state
    logic now requires at least one evaluated resource to call a node Compliant; a resource-less
    report is marked **Stale / No data** (a distinct, non-green state that sorts above Compliant),
    so an empty `0/0` can no longer masquerade as healthy. This is the dashboard-side counterpart
    to the pull-server report-size fix (#79).
- Pull server now accepts large consistency reports from the master node (#79)
  - The `web.config` generated by `xDscWebService` set no request-size limits, so the pull server
    ran on framework defaults — in particular the WCF `maxReceivedMessageSize` of **64 KB**. The
    master SharePoint node carries the full farm configuration (SPFarm, every service application,
    search topology, certificates, web applications), so its consistency report (~76 KB) exceeded
    that limit and `SendReport` was rejected with HTTP 413 (`RequestEntityTooLarge`) — the
    consistency check ran fine but the report never posted, leaving the master permanently
    invisible (stale, empty report) on the compliance dashboard. `CfgAppPull` now raises the WCF
    `webHttpBinding` `maxReceivedMessageSize` (the decisive limit) to 30 MB via a `Script` that
    patches the generated `web.config`, and also raises the ASP.NET `maxRequestLength` and IIS
    `maxAllowedContentLength` to 30 MB via two `WebConfigProperty` resources so no other layer
    caps the upload.
- OOS nodes no longer perform the domain join in DSC (#77)
  - The `IsOOSServer` Node block still declared `Computer JoinDomain` and a
    `PendingReboot RebootOnSignalFromJoinDomain`, even though every node is domain-joined by the
    init script (`Add-DscNodeToDomain.ps1`) before the pull runs — as the SharePoint nodes already
    are. `PendingReboot` re-detected a phantom post-join reboot on every consistency check, so the
    OOS node was reported **Non-Compliant** on each pass. Both resources (and the now-unused
    `ComputerManagementDsc` import) were removed, and `Group AddSPSetupAccountToAdminGroup` no
    longer depends on the reboot, matching the SharePoint node blocks.
- Distributed Cache is now provisioned in a deterministic order across cache nodes (#75)
  - On an HA farm with more than one cache node (`IsAFCache`), every cache node emitted
    `SPDistributedCacheService Ensure='Present'` **without** `ServerProvisionOrder`, so each node
    independently ran `Add-SPDistributedCacheServiceInstance` followed by the resource's
    *farm-wide* stop / resize / start sequence at the same time. The nodes raced each other on the
    30-minute *"waiting for distributed cache to stop/start on all servers"* loops, leaving the
    cluster half-provisioned and reporting non-deterministic drift (one node compliant, the other
    stuck). MinRole (`WebFrontEndWithDistributedCache` / `DistributedCache`) flags a stopped cache
    host as non-compliant but does **not** start the Distributed Cache instance itself, so each
    cache node must provision its own instance through DSC. The ordered list of cache nodes is now
    passed to every `SPDistributedCacheService` as `ServerProvisionOrder`, the native SharePointDsc
    mechanism that serialises provisioning: each node waits for the previous cache host to come
    online before it acts. In steady state `Test` short-circuits on the already-provisioned nodes,
    so the farm-wide resize runs only when a host actually needs (re)provisioning. Single-cache-node
    farms are unaffected (the order list contains just that node and the wait loop exits
    immediately).
- Search topology now waits for secondary search nodes to join the farm (#72)
  - On a multi-node search farm, the search master built `SPSearchTopology` (assigning search
    components to every search node) with only a local dependency, so it could run before a
    secondary search node had finished joining the farm — failing with *"the search service
    instance is not online on server &lt;node&gt;"* (a transient Failed state that self-heals on
    the next pull). The search master now emits a `WaitForAll` on the other search nodes'
    farm-join log before the topology runs. Only emitted when a second search node exists, so
    single-search-node farms (the default sample) are unchanged. The search-master role filter
    was also aligned to the explicit `Search` / `ApplicationWithSearch` set used elsewhere
    (previously a `-like "*Search*"` match).
- `CfgAppSql` now adds the setup account to the local Administrators group (#70)
  - The `SqlProtocol`, `SqlProtocolTcpIP` and `SqlSecureConnection` resources run under `$SETUP`
    and perform Windows-level operations (service control, `HKLM` registry, certificate
    private-key ACL) that require local administrator rights. `$SETUP` is a SQL sysadmin but was
    not a local admin, so they failed with *Access is denied* / *Requested registry access is
    not allowed* / missing `SeSecurityPrivilege`. A `Group` resource (RunAs `$ADSETUP`) now adds
    the new `NonNodeData` node `LocalAdmins` accounts to the local `Administrators` group before
    those resources run, mirroring `CfgAppSps`.

## [1.7.3] - 2026-08-31

### Changed

- The Edge `AuthServerAllowlist` registry key is now optional and opt-in (#55)
  - `CfgAppSps` used to write the Microsoft Edge Integrated Windows Auth policy
    `HKLM\SOFTWARE\Policies\Microsoft\Edge\AuthServerAllowlist` unconditionally on every
    SharePoint node, with a hardcoded `*app1*` host pattern (a dev/test leftover that does not
    generalize). This is a **browser** policy normally owned centrally by GPO / Intune. It is
    now driven by a new optional `NonNodeData.SharePoint.EdgeAuthAllowlist` block: omitted by
    default (the resource is not emitted, so GPO/Intune stays authoritative), written only when
    `Enabled = $true`. The host patterns come from the optional `Hosts` list and default to
    `*<DomainName>*` (every host in the domain) — the hardcoded `*app1*` is removed. The value
    is written with `Force` so it overwrites an existing (e.g. GPO-set) value instead of
    failing. `wiki/Configuration.md` documents the block and a Pester guard
    (`scripts/test/EdgeAuthAllowlist.Tests.ps1`) prevents the always-on / hardcoded key from
    being reintroduced.

## [1.7.2] - 2026-08-31

### Fixed

- Search topology now accepts nodes with the `ApplicationWithSearch` MinRole (#52)
  - The six `SPSearchTopology` component assignments in `CfgAppSps`
    (`Admin`, `Crawler`, `ContentProcessing`, `AnalyticsProcessing`, `QueryProcessing`,
    `IndexPartition`) filtered strictly on `SPServerRole -eq 'Search'`. A node declared with
    the documented `ApplicationWithSearch` MinRole (a combined Application + Search server)
    and the six `Is*` component flags matched none of them, so the Search Service Application
    topology was provisioned empty on a 2-server farm with no dedicated `Search` node — even
    though MinRole had accepted and deployed the role. The filters now accept both roles
    (`SPServerRole -in @('Search', 'ApplicationWithSearch')`). The `$SPSSearchMaster` node
    selector already matched `*Search*`, so only the topology filters needed widening.
  - `scripts/sps/CfgAppSps.psd1` ships a commented 2-server example (a combined
    `ApplicationWithSearch` node + a `WebFrontEndWithDistributedCache` node) alongside the
    default 3-node search layout, and `wiki/Configuration.md` documents the combined-node
    scenario. A static + behavioural Pester guard (`scripts/test/SearchTopology.Tests.ps1`)
    prevents the strict filter from being reintroduced.

## [1.7.1] - 2026-08-31

### Fixed

- `SPFarm` no longer fails MOF compilation with an empty
  `DatabaseServerCertificateHostName` (#51)
  - When `NonNodeData.SQL.DatabaseConnectionEncryption` was `Optional` (the default) and no
    `NonNodeData.SQL.DatabaseServerCertificateHostName` was configured, `CfgAppSps` passed the
    resolved empty string to the `SPFarm` resource. SharePointDsc's `MSFT_SPFarm` decorates
    `DatabaseServerCertificateHostName` with `[ValidateNotNullOrEmpty()]`, so compilation
    failed with *"Cannot validate argument on parameter 'DatabaseServerCertificateHostName'
    because it is an empty string"* — even though the parameter is not needed at the
    `Optional` level. Both `SPFarm` blocks (`APPLICATION_SpsCreateSPFarm` and
    `APPLICATION_SpsJoinSPFarm`) now build their properties via splatting and add
    `DatabaseServerCertificateHostName` only when a host name is configured. The
    `Mandatory` / `Strict` fail-fast (which still requires the host name) is unchanged. A
    static Pester guard (`scripts/test/CfgAppSps.Tests.ps1`) prevents the property from being
    reintroduced as an unconditional key.

## [1.7.0] - 2026-07-08

### Added

- SQL Server connection encryption (TLS) (#27, #42)
  - `CfgAppSql` can now force TLS encryption of SQL Server connections, opt-in via
    `NonNodeData.SQL.ForceEncryption` (secure-by-default in the sample). It imports the
    pre-staged SQL certificate (`CertificateName`, default `SQLServerCert`) into
    `LocalMachine\My` with `PfxImport` and binds it to the instance with
    `SqlSecureConnection` (`ForceEncryption`, `ServiceAccount`). `CfgAppSps` imports the
    SQL certificate's public `.cer` into `LocalMachine\Root` on every SharePoint node so
    it trusts the SQL TLS chain, and drives the `SPFarm` `DatabaseConnectionEncryption`
    from `NonNodeData.SQL.DatabaseConnectionEncryption`.
  - The default level is `Optional` (traffic is encrypted because the SQL tier forces it;
    robust with the kit's SQL aliases and applies on both new and existing farms).
    `Mandatory` / `Strict` additionally validate the certificate chain and host name and
    require `NonNodeData.SQL.DatabaseServerCertificateHostName` to be set to a name in the
    SQL certificate SAN (the SQL alias never matches it). Note that
    `DatabaseConnectionEncryption` is honoured only when the configuration database is
    first created / joined — SPFarm does not change it on an already-joined farm.
- SQL maintenance plan — Ola Hallengren Maintenance Solution (#31)
  - `CfgAppSql` can install the [SQL Server Maintenance Solution](https://ola.hallengren.com)
    (backups, index maintenance, integrity checks), opt-in via
    `NonNodeData.SQL.InstallMaintenanceSolution`. `Initialize-SoftwarePackages` downloads
    `MaintenanceSolution.sql` into the SQL source folder, so it is staged to the node with
    the rest of the SQL media (no runtime download on offline nodes). A `SqlScript`
    resource runs it under the SQL sysadmin RunAs and is idempotent (skipped once the
    `CommandExecute` procedure exists). The script is not bundled with the kit;
    `scripts/sql/README.md` documents the feature, the tunable `DECLARE` parameters, and
    credits Ola Hallengren. Job schedules are intentionally left to the SQL administrator.

## [1.6.1] - 2026-07-08

### Fixed

- CfgAppSql no longer sets an invalid `RestartService` property on the SQL protocol
  resources (#40)
  - The `SqlProtocol` (`MIDDLEWARE_SqlProtocolTcpEnabled`) and `SqlProtocolTcpIP`
    (`MIDDLEWARE_SqlProtocolTcpIP`) resources set `RestartService = $true`, which is not a
    valid property in SqlServerDsc 17.5.1 — the DSC parser rejects it and MOF compilation
    fails. Both resources expose `SuppressRestart` (default `$false`) and `RestartTimeout`
    instead. The property is removed; the default `SuppressRestart = $false` already
    restarts the service when a protocol change requires it, so TCP/IP enablement still
    takes effect.

## [1.6.0] - 2026-07-07

### Changed

- Office Online Server integration is skipped when no OOS node is declared (#37)
  - On the SharePoint master, the OOS trusted root authority (`SPTrustedRootAuthority`
    for the Office Online CA certificate), the WOPI binding
    (`SPOfficeOnlineServerBinding`) and the PDF suppression settings
    (`SPOfficeOnlineServerSupressionSettings`) were provisioned unconditionally.
    On a farm that declares no `IsOOSServer` node this referenced
    `NonNodeData.OOS` / the `OfficeOnlineCert` that such a farm may legitimately
    omit, and pushed a WOPI binding for a server that does not exist. The three
    resources are now gated on the presence of at least one `IsOOSServer` node,
    mirroring the gating already applied to the OOS install Node block.

### Fixed

- `NonNodeData.OOS.AllServers` is validated against the declared OOS nodes (#38)
  - `AllServers` feeds the `Servers` list of the OOS cumulative update
    (`OfficeOnlineServerProductUpdate`). When it did not list every node carrying
    the `IsOOSServer` role, the CU was applied to an incomplete set of machines
    while the farm still reported those nodes (the shipped sample even drifted,
    with `AllServers = @('OOS')` while the node is `OOS1`). `CfgAppSps.ps1` now
    throws at compile time when any `IsOOSServer` NodeName is missing from
    `AllServers` (only when the farm declares an OOS node), a matching Pester
    assertion covers the invariant, and the sample `AllServers` is corrected to
    `@('OOS1')`.

## [1.5.0] - 2026-07-07

### Added

- The domain controller publishes DNS A records for the farm host names (#33)
  - `CfgAppPdc` gains an optional `NonNodeData.DnsRecords` list
    (`@{ Name; IPAddress }`) and creates each A record in the domain zone with
    `Add-DnsServerResourceRecordA`, so the SharePoint web-application and Office
    Online host names (`sharepoint.<domain>`, `oosweb.<domain>`) resolve.
    Without them, farm creation fails at the WOPI binding step with
    "The server did not respond". Native DnsServer module (no new dependency),
    idempotent per record.
- Optional domain-join helper for cloud nodes (#18)
  - New `scripts/init/Add-DscNodeToDomain.ps1` (+ `.psd1`) points a node's DNS at
    the domain controller and joins it to Active Directory before the node's DSC
    configuration is applied. A freshly provisioned cloud VM (e.g. Azure, whose
    default DNS is 168.63.129.16) cannot otherwise resolve or join the domain.
    The helper is idempotent (skips when already a member), sets DNS only when
    `DnsServers` is provided (on-prem nodes with working DNS leave it `@()`),
    waits for the domain LDAP SRV record, joins with the `Secrets.psd1`
    `JoinAccount` credential (`ADSETUP` by default) honouring an optional
    `OUPath`, and restarts after a readable countdown (`RestartDelaySec`).
- The pull server now publishes the SoftwarePackages SMB share (#19)
  - `CfgAppPull.ps1` creates `<Drives.Data>\SoftwarePackages` and publishes it as
    the SMB share named after the last segment of `NonNodeData.SourcePath`
    (native `New-SmbShare`, no new DSC module, idempotent). A new optional
    `NonNodeData.SoftwarePackagesShare.ReadAccess` list (default
    `'Authenticated Users'`) lets production lock the share down. Nodes no longer
    need the share created by hand before they can pull binaries.
- Dashboard `-Action Install` provisions the node manifest share (#23)
  - `SPSDscDashboard.ps1 -Action Install` now creates the `NodeManifestPath`
    folder and publishes it as an SMB share (member nodes write their
    `<NodeName>.json` there at LCM registration via `CfgLcmPull.ps1
    -NodeManifestPath`). Name and write access come from an optional
    `NodeManifestShare` block in `SPSDscDashboard.psd1` (default share name = the
    folder leaf, default `ChangeAccess = 'Authenticated Users'`). A UNC
    `NodeManifestPath` is left untouched. `-Action Default` is unchanged.

### Changed

- Faster software-package downloads (#16)
  - `Initialize-SoftwarePackages.ps1` sets `$ProgressPreference = 'SilentlyContinue'`
    (the Invoke-WebRequest progress bar made multi-GB downloads an order of
    magnitude slower on Windows PowerShell 5.1) and adds an `Invoke-SPSDownload`
    helper that prefers `Start-BitsTransfer` (resumable, faster) and falls back to
    `Invoke-WebRequest` when BITS is unavailable.

### Fixed

- Remote Event Log Management firewall rule no longer drifts every pass (#35)
  - The `SYSTEM_EnableRemoteEventLogManagement` Script tested the `Domain` profile
    but enabled the rule with `-Profile Any`, so its Test never matched its Set and
    the resource re-ran every consistency check (a permanent, error-free drift on
    all four configs). The Test now checks the `Any` profile.
- CfgAppSps default disk Ids match the SharePoint VMs (no temp disk) (#32)
  - `CfgAppSps.psd1` shipped the temp-disk layout (0/2/3), but the SharePoint VM
    sizes (APP / SCH / WFE) have no Azure temp disk, so their real layout is 0/1/2.
    Defaulted DATA to disk Number 1 and LOGS to Number 2; a VM with a temp disk
    still shifts to 0/2/3 (as PDC/PULL/SQL use).
- Extracted ISO content is now unblocked (Mark-of-the-Web) (#30)
  - `Initialize-SoftwarePackages` unblocked directly-downloaded files but not
    content extracted from ISOs. Mounting a downloaded ISO propagates the
    Mark-of-the-Web to the copied files, so `prerequisiteinstaller.exe` stayed
    blocked and SharePoint's `SPInstallPrereqs` failed. The extracted content is
    now unblocked recursively.
- SQL Server TCP/IP protocol is now enabled, not just its port (#29)
  - `CfgAppSql` set the IPAll TCP port but never enabled the TCP/IP protocol, so
    Configuration Manager showed TCP/IP = Disabled and the instance listened on no
    TCP port — SharePoint and remote clients failed with "SQL Server does not exist
    or access denied". A `SqlProtocol` resource now enables TcpIp (with a service
    restart) before the port is set.
- CfgAppSps CU references now match the package manifest (#28)
  - The SharePoint (`UberCumulativeUpdate`) and OOS (`CUFileName`) cumulative
    updates referenced by `CfgAppSps.psd1` pointed at older KBs than
    `Initialize-SoftwarePackages.psd1` downloads, so a fresh farm's patch step
    looked for a CU that was never fetched. Aligned to the downloaded CUs
    (SharePoint `kb5002863`, OOS `kb5002871`).
- Dashboard shows a node's last real state while a run is in flight (#34)
  - A node whose LCM is mid-consistency-check has an in-progress report on top
    (no Status, sentinel `EndTime`); the dashboard picked it and showed `Unknown`,
    hiding the real state. It now selects the most recent report with a definitive
    Status (Success/Failure).
- Dashboard renders node errors and timestamps cleanly (#25)
  - Failed-node error banners showed raw report JSON with undecoded `\uXXXX`
    escapes; they now display the human-readable `ErrorMessage`. A node with no
    valid report yet (e.g. mid `Update-DscConfiguration`) showed the sentinel
    date `1899-12-30`; it now renders `—`.
- CfgAppSql no longer creates a duplicate SqlLogin for the FARM account (#24)
  - When the farm account is also a SQL sysadmin (the default posture), the
    `SQLSysAdministrators` loop and the separate `MIDDLEWARE_SqlLogin_FARM` block
    created two `SqlLogin` resources for the same login, which DSC rejected with
    "conflicting values of PsDscRunAsCredential". The FARM login is now created
    only when it is not already in `SQLSysAdministrators`, and the dependent
    dbcreator / securityadmin `SqlRole` grants point at whichever login exists.
- SQL configuration resources run under a SQL sysadmin account (#26)
  - `SqlLogin` / `SqlRole` / `SqlMemory` / `SqlMaxDop` / `SqlProtocolTcpIP` ran
    with `PsDscRunAsCredential = $ADSETUP`, which `SqlSetup` never grants sysadmin,
    so every SQL resource failed with "Failed to connect to SQL instance"
    (SQLCOMMON0019). They now run under `$SETUP` (a member of the default
    `SQLSysAdministrators`, so a sysadmin from install).
- PDC `WaitForADDomain` no longer loops after a new-forest promotion (#17)
  - Removed `Credential = $ADSETUP` / `WaitForValidCredentials = $true` from
    `WaitForADDomain WaitForDCReady`: on the DC itself (running as SYSTEM) that
    impersonated a domain account this configuration has not created yet, so the
    resource never found the DC and looped `WaitTimeout` × `RestartCount`.
- Pull server MOF can now be applied when document encryption is enabled (#20)
  - Added `CertificateID = $Node.Thumbprint` to the pull server's
    `LocalConfigurationManager` block (matching SQL/SPS/PDC), so the LCM can
    decrypt the encrypted MOF instead of failing with "The Local Configuration
    Manager is not configured with a certificate". The pull quick-start now also
    documents the `Set-DscLocalConfigurationManager` meta-config step.
- Pull server resolves its own certificate paths locally (#22)
  - `CfgAppPull.ps1` derives the `DscPull` `.cer` / `.pfx` paths from the local
    Data drive (`<Drives.Data>\<share leaf>`, e.g. `F:\SoftwarePackages`) instead
    of its own UNC share, removing a chicken-and-egg (the share is published by
    the same MOF, so the UNC did not resolve at first apply and `xDscWebService`
    failed on the `0000…` sentinel thumbprint). The other configurations keep
    reading from the UNC share.

## [1.4.0] - 2026-07-06

### Added

- Automatic data-disk initialisation during node bootstrap (#15)
  - New `scripts/init/Initialize-DscDisks.ps1` prepares a node's data disks from
    the same `NonNodeData.Disks` block the configuration uses (read via
    `-ConfigPath`). It onlines each raw non-`OS` disk, applies a GPT partition,
    NTFS-formats it with the requested `FSLabel` / `AllocationUnitSize` and
    assigns the drive letter — so a brand-new farm has its volumes before
    anything writes to them, with no manual `Get-Disk` / `Format-Volume` step.
    Disk preparation is a one-time node-prep action, so it runs during bootstrap
    (like the domain join and module install) rather than inside the recurring
    application MOF. The script uses native Windows Storage cmdlets (no extra DSC
    module), is idempotent, and is **non-destructive** — a disk already carrying
    data is reported and left intact, never reformatted.
  - Every configuration (`CfgAppSql` / `CfgAppSps` / `CfgAppPdc` / `CfgAppPull`)
    declares its physical disks in a new authoritative `NonNodeData.Disks` array
    (`Id` / `Letter` / `Type` / `FSLabel` / `AllocationUnitSize`). Disks are keyed
    by disk **Number** (`Get-Disk`), portable across bare-metal, VMware, Hyper-V
    and Azure — not an Azure LUN. The `OS` disk (`Type = 'OS'`) is never touched.
  - New `NonNodeData.ManageDisks` boolean (default `$true`). Set it to `$false`
    when the customer manages their own storage: `Initialize-DscDisks.ps1` then
    does nothing, but the derived `Drives` hashtable is still produced so every
    path resolves.

### Changed

- `NonNodeData.Drives` is now DERIVED, not hand-written (#15)
  - Each `Cfg*.ps1` builds `NonNodeData.Drives = @{ Data; Logs; Temp }` from the
    new `Disks` array (keyed by `Type`) immediately after loading the psd1, so a
    drive letter is declared exactly once (in `Disks`) instead of duplicated.
    All existing `Drives.Data` / `Drives.Logs` / `Drives.Temp` consumers keep
    working unchanged; `Temp` falls back to the `Data` letter when no dedicated
    `Temp` disk is declared. FSLabels follow an UPPERCASE convention
    (`SYSTEM` / `DATA` / `LOGS` / `TEMP`), and every tier declares at least the
    three baseline disks. SQL `DATA` / `LOGS` volumes use a `64KB` allocation
    unit size per SQL Server best practice.
  - `ConfigData.Tests.ps1` derives `Drives` from `Disks` the same way and adds a
    `NonNodeData Disks` check block (required per-disk keys, one `OS` disk,
    unique `Id`s and `Letter`s, `SYSTEM` / `DATA` / `LOGS` present).

## [1.3.1] - 2026-07-02

### Changed

- Sample share host moved off the domain controller (#13)
  - Every sample and wiki reference to the `SoftwarePackages` share now points at
    `\\PULL\Softwarepackages` (a member server) instead of `\\PDC1\Softwarepackages`
    (the domain controller). The v1.2.2 docs already required hosting the share on
    a member server — a node holds a machine session to the DC, and Windows refuses
    a second identity to the same server, so a share on the DC fails at apply with
    "Access is denied" — but the samples still pointed at the DC.
- Certificate paths are now DRY (#13)
  - `CfgAppSql`/`CfgAppSps`/`CfgAppPdc`/`CfgAppPull` psd1 cert entries carry only
    the `.cer` / `.pfx` **file name** (`CerFileName` / `PfxFileName`); the full path
    is derived by the Cfg*.ps1 scripts from the single `NonNodeData.SourcePath`.
    The share host is therefore declared exactly once per configuration — changing
    servers is a one-line edit and the `SourcePath`/`CertPath` divergence that
    caused earlier PDC1↔PULL mismatches can no longer happen. An explicit
    `CertPath` / `PfxPath` on an entry is still honoured (backward compatible).
    `NonNodeData.SourcePath` was added to the PDC and PULL configurations, and the
    `ConfigData.Tests.ps1` cert checks accept either the file-name or explicit-path
    form.

## [1.3.0] - 2026-07-02

### Added

- `scripts/dashboard/SPSDscDashboard.ps1` + `SPSDscDashboard.psd1` (#6, #8, #9, #10, #11)
  - New DSC compliance dashboard tool, driven by `-Action` and configured by a
    tracked `SPSDscDashboard.psd1` settings file (matching the SPSWakeUp `-Action`
    and SPSUserSync `.psd1` conventions). Actions: `Default` generates a
    self-contained, dependency-free `Dashboard.html` (inline CSS/JS, SVG donut — no
    CDN) classifying every node as Compliant / Non-Compliant / Failed /
    Unresponsive with drift counts, last-report time, a per-node detail view and a
    persisted OS-aware light/dark theme toggle; `Install` registers/updates a
    Scheduled Task that refreshes it on a schedule into the IIS-served folder;
    `Uninstall` removes it. `-MockDataPath` renders offline. The node list comes
    from a shared manifest folder (populated by `CfgLcmPull.ps1`) queried via the
    keyed OData endpoint `Nodes(AgentId='…')/Reports`, because the classic pull
    server's OData API cannot enumerate nodes — `GET /Nodes` returns HTTP 400
    *"resourceKeys is unexpected for MSFT.DSCNode"* (#8). The refresh schedule
    enforces a 30-minute floor: nodes only report on their LCM consistency interval
    (typically 60-120 min), so a shorter refresh adds load without newer data (#10).
    Runs the task as SYSTEM by default; supports a domain `RunAsUser` for remote
    manifests. (Consolidates the earlier `New-SPSDscDashboard.ps1` and
    `Register-SPSDscDashboardTask.ps1` into one `-Action`-driven script (#11).)
    The script exposes only `-Action`, `-InstallAccount` and `-InputFile`; every
    other setting lives in the tracked `SPSDscDashboard.psd1`. The refresh task is
    created in the `\SharePoint\` Task Scheduler folder (configurable via
    `Schedule.TaskPath`), alongside the other SPS* project tasks.
- `scripts/dashboard/README.md` and `scripts/dashboard/samples/`
  - Dashboard documentation plus a `mock-data.json` fixture and `New-MockData.ps1`
    so the page can be generated and reviewed without a live pull server.

### Changed

- `scripts/pull/CfgLcmPull.ps1` (#7, #8)
  - Enriched the LCM pull registration: added `-UpdateNow` (trigger the first pull
    immediately so the node applies its config and sends its first status report
    right away) and `-DomainDefaultsPath`, which resolves `-DSCRegistrationKey` /
    `-DSCPullServerUrl` per Active Directory domain from a git-ignored
    `CfgLcmPull.DomainDefaults.psd1` (template `*.sample.psd1` tracked). HTTPS/443
    and the `ReportServerWeb` block are kept so nodes report to the dashboard.
  - Added `-NodeManifestPath`: after registering, each node publishes a
    `<NodeName>.json` (NodeName + AgentId + ConfigurationNames) to a shared folder
    so the compliance dashboard can enumerate nodes (also resolvable per-domain via
    the `NodeManifestPath` key in the defaults file).

## [1.2.2] - 2026-07-02

### Fixed

- LCM decryption certificate (`CertificateID`)
  - Since 1.2.0 made MOF encryption mandatory, every node's MOF carries encrypted
    credentials, but no LCM configuration told the LCM which certificate to
    decrypt them with. `Start-DscConfiguration` / `Test-DscConfiguration` failed
    on the first resource with *"The Local Configuration Manager is not configured
    with a certificate"*. `CfgAppSql.ps1`, `CfgAppSps.ps1` and `CfgAppPdc.ps1` now
    set `LocalConfigurationManager.CertificateID = $Node.Thumbprint`, and
    `CfgLcmPull.ps1` sets `Settings.CertificateID` (resolved from the local
    `CN=DSC Encryption` certificate or the new `-CertificateThumbprint`).
- Share-copy credential harmonised on `$SETUP`
  - The `File` resources that copy binaries from the SoftwarePackages share used
    three different accounts (`$PULLSETUP` in SQL, `$ADSETUP` for the SharePoint
    and OOS copies). They now all use `$SETUP` (svcspssetup), so a single account
    needs Read on the share. Genuine Active Directory operations keep `$ADSETUP`.
- `Initialize-DscEncryption.ps1` certificate drift
  - The script always re-exported the public `.cer` but only exported the private
    `.pfx` when `-PfxPassword` was supplied, so rotating without it left a stale
    `.pfx` and nodes failed with *"Decryption failed"*. `-Force` now requires
    `-PfxPassword`, and the script verifies the `.cer`, the `.pfx` and the active
    certificate all share one thumbprint.

### Added

- `Initialize-DscNode.ps1` hardening
  - Post-import validation that the certificate installed in the node's store
    matches the share's `.cer` thumbprint (and has its private key), flagging the
    mismatch that otherwise surfaces later as *"Decryption failed"*.
  - `-PullMode` / `-SkipModules` switches to skip the local `Install-Module` phase
    (in Pull mode the pull server serves the modules as `.zip` packages).
  - `-ShareAccessCredential` to verify the share-copy account can actually read
    the SoftwarePackages share before the DSC apply does.
- `CfgLcmPull.ps1`: `-CertificateThumbprint` / `-CertificateSubject` parameters to
  control the LCM decryption certificate lookup.

### Changed

- Wiki (`Securing-Credentials`, `Usage`, `Getting-Started`)
  - Document that the LCM `CertificateID` must be set (apply the `*.meta.mof` with
    `Set-DscLocalConfigurationManager` before pushing), the `-Force`/`-PfxPassword`
    rotation guard-rail, hosting the SoftwarePackages share on a member server
    (not a domain controller) with `svcspssetup` Read, and running
    `Initialize-DscEncryption.ps1` on the authority host only. New troubleshooting
    rows for *"LCM is not configured with a certificate"* and *"Decryption failed"*.

## [1.2.1] - 2026-07-02

### Fixed

- `scripts/pull/CfgAppPull.ps1`
  - Removed the `Script MIDDLEWARE_PullServer_DscServiceAcl` resource that granted
    the pull-server AppPool identity write access to the DSC service folder via
    `Get-Acl` / `Set-Acl`. That folder is owned by `NT SERVICE\TrustedInstaller`
    and grants SYSTEM / Administrators only *Modify* (no Change-Permissions /
    WRITE_DAC), so `Set-Acl` failed at apply time with
    *"Attempted to perform an unauthorized operation"* — breaking the whole PULL
    `Start-DscConfiguration` run. The grant is now a dedicated post-configuration
    script (see Added) that takes ownership first, which the DSC consistency loop
    should not do.

### Added

- `scripts/pull/Set-SPSPullServerPermission.ps1`
  - New one-shot, elevated post-configuration script that grants the pull-server
    AppPool identity Modify on the DSC service folder (`takeown /a` then
    `icacls /grant …:(OI)(CI)M`), so the ESENT repository (`Devices.edb`) can be
    created. The AppPool identity is resolved from `Secrets.psd1` (`IISPULLAPP`)
    by default so it always matches the account `CfgAppPull.ps1` assigns, with
    `-AppPoolIdentity` as an explicit override. Idempotent, `-WhatIf`-aware, and
    parameterised by `-SecretsFile` / `-AppPoolSecretName` / `-DscServicePath` /
    `-TakeOwnership`, with a final verification.
- `scripts/pull/Publish-SPSPullModules.ps1`
  - New script that packages the pinned DSC resource modules as
    `<Name>_<Version>.zip` + checksum into the pull server's `Modules` folder, so
    Pull-mode nodes can download the resources their MOF imports (without them the
    LCM fails at apply time with *"could not find the module"*). Reads the module
    list from `Initialize-DscNode.psd1` by default, or derives it from a
    configuration's `Import-DscResource` lines via the AST with
    `-ConfigurationScriptPath` (replacing the fragile string-matching of the older
    ad-hoc `PrepareModules.ps1`). Idempotent, `-WhatIf`-aware, and parameterised by
    `-ManifestPath` / `-ModulePath` / `-SourceModulesPath`.
- `scripts/pull/README.md`
  - Documents the end-to-end pull workflow (stand up server → grant permission →
    publish modules → publish MOFs → register LCMs with `-UpdateNow` → watch the
    dashboard) and why the ACL grant is a separate privileged step rather than a
    DSC resource.
- `.gitignore`
  - Added a properly tracked `.gitignore` (ignoring `.vscode/`, `**/.DS_Store`,
    and the real `CfgLcmPull.DomainDefaults.psd1`), dropping the historical
    self-ignore line that kept `.gitignore` untracked across branches.

### Changed

- `wiki/Usage.md`
  - The pull-server option now documents the mandatory
    `Set-SPSPullServerPermission.ps1` step and points at `scripts/pull/README.md`.

## [1.2.0] - 2026-07-01

### Added

- `scripts/test/MofEncryption.Tests.ps1` / `scripts/test/Invoke-MofEncryptionTest.ps1`
  - New post-compile Pester v5 guard-rail that scans compiled MOF files and fails
    (exit code 1) if any credential `Password` value is not a CMS-encrypted blob,
    or if a credential-bearing MOF is missing the `ContentType="PasswordEncrypted"`
    marker. Catches the most dangerous DSC mistake — shipping a MOF whose
    credentials were compiled in clear text — and is wired for CI / release gates.
- `wiki/Securing-Credentials.md`
  - New dedicated page documenting why MOF credential encryption is mandatory, the
    end-to-end flow (`Initialize-DscEncryption` → import `.pfx` per node → compile →
    verify), the clear-text-vs-CMS before/after, certificate rotation with `-Force`,
    and a troubleshooting table.
- `.editorconfig`
  - Locks repository encoding and formatting: `*.ps1` / `*.psd1` / `*.psm1` are
    `utf-8-bom` (Windows PowerShell 5.1 reads a BOM-less file as ANSI, corrupting
    non-ASCII characters at runtime); `*.md` / `*.yml` / `*.yaml` / `*.json` stay
    BOM-less (YAML linters and `dsc.exe` reject a BOM).

### Changed

- `scripts/test/ConfigData.Tests.ps1`
  - The wildcard AllNodes baseline check no longer requires
    `PSDscAllowPlainTextPassword = $true` — which wrongly failed a *secured*
    configuration (the state left by `Initialize-DscEncryption.ps1`). It now
    validates the encrypted branch instead: when
    `PSDscAllowPlainTextPassword = $false`, the wildcard must carry a
    `CertificateFile` and a 40-hex-char `Thumbprint`; when the config isn't yet
    encrypted it is skipped with a reminder (the post-compile MofEncryption
    guard-rail is the hard gate).
- **Encoding** — every `*.ps1` / `*.psd1` under `scripts/` is now UTF-8 **with BOM**
  (13 previously BOM-less files converted; the 4 already-BOM files unchanged), so
  Windows PowerShell 5.1 always reads them as UTF-8. No functional content change.
- `README.md`
  - New **Security** section stating that credentials are encrypted and that
    compiling them in clear text is not a supported configuration, with the
    four-step mandatory flow and a link to the new wiki page.
- `wiki/Getting-Started.md`
  - Certificate generation (step 3) is now flagged **mandatory** with a security
    call-out; a new post-compile step runs `Invoke-MofEncryptionTest.ps1` as a gate.
- `wiki/Usage.md`
  - New "Verify the MOFs are encrypted" gate documented right after compilation.

### Fixed

- `scripts/pull/CfgAppPull.ps1`
  - Certificate import no longer references the undefined `$PFXCred` variable.
    The shared `$PFXCred` was removed in 1.1.0 when PDC and SPS moved to
    per-certificate PFX passwords, but `CfgAppPull.ps1` was missed and kept
    pointing at it &mdash; so `PfxImport.Credential` compiled to `$null` and the
    pull-server certificate import would fail at apply time. It now resolves the
    per-cert PSCredential via `(Get-Variable -Name $getCertInfo.Name -ValueOnly)`,
    the same pattern used by `CfgAppPdc.ps1` / `CfgAppSps.ps1`.
- `scripts/sps/CfgAppSps.psd1`
  - Added the missing `Services.SearchService.Topology.FirstPartitionDirectory`
    key. `CfgAppSps.ps1` builds `SPSearchTopology.FirstPartitionDirectory` as
    `<Drives.Data>\<...FirstPartitionDirectory>`; with the key absent the search
    index location silently compiled to the bare data-drive root (e.g. `F:\`).
    Defaults to `OfficeServer\Index` (&rarr; `F:\OfficeServer\Index`).

### Changed

- `scripts/pull/CfgAppPull.ps1`
  - Brought in line with the standard configuration-script template already used
    by PDC / SQL / SPS: `#Requires -Version 5.1` + `#Requires -RunAsAdministrator`,
    full comment-based help, `[CmdletBinding()]`, the `-OutputPath` parameter and
    MOF-path override pattern, timestamped compile-progress logging, and an
    enriched `catch` block that surfaces the failing script, line and message.
    Cleared cosmetic drift (`write-host` &rarr; `Write-Host`, `Throw` &rarr;
    `throw`, `-verbose` &rarr; `-Verbose`, doubled `-Path` spacing).
- `scripts/pull/CfgAppPull.psd1`
  - Renamed the pull-server certificate entry `DscPull` &rarr; `DscPullCert` so it
    matches the `Secrets.psd1` entry and the PDC/SPS naming, keeping the per-cert
    PFX-password lookup consistent across the kit.
- `scripts/sql/CfgAppSql.ps1`
  - The SQL Server engine and Agent Windows service names are now derived from
    `SQLInstanceName` (`MSSQLSERVER` / `SQLSERVERAGENT` for the default instance,
    `MSSQL$<Instance>` / `SQLAgent$<Instance>` for a named instance) instead of
    being hard-coded to the default-instance names.
- `scripts/sps/CfgAppSps.ps1`
  - Removed a dead `if ($Node.IsADSServer)` branch in the Office Online Server
    node that referenced `[WaitForADDomain]WaitForDCReady`, a resource not
    declared in that node. OOS servers always domain-join through the existing
    `Computer JoinDomain` / `PendingReboot` path.
- `scripts/test/ConfigData.Tests.ps1`
  - The `NonNodeData common` block now gates the `SourcePath` assertions behind
    the presence of a media-copying product (SPS/OOS/SQL) and validates only the
    drive letters each config actually declares, so the suite runs clean against
    the PDC and PULL configurations (as the suite synopsis already advertised).

### Added

- `scripts/test/ConfigData.Tests.ps1`
  - New **Search service topology** checks: when a `SearchService` is declared,
    `Topology.FirstPartitionDirectory` must be present and must be a relative path
    (it is concatenated onto `<Drives.Data>\`). Catches the bare-drive-root
    regression fixed above before a MOF is compiled.

## [1.1.0] - 2026-06-15

### Added

- `scripts/sps/CfgAppSps.psd1` / `scripts/sps/CfgAppSps.ps1`
  - New optional `NonNodeData.SharePoint.LanguagePacks` array (e.g.
    `@('fr-fr','es-es')`) drives a data-driven loop that emits one
    `SPInstallLanguagePack` resource per locale, each chained through
    `DependsOn` so installs stay sequential. Omit the key or set it to `@()`
    to skip Language Pack installation entirely; the SharePoint CU resource
    then depends directly on `SPInstall` (no dangling references).
    Reference:
    <https://learn.microsoft.com/en-us/sharepoint/install/install-or-uninstall-language-packs-subscription>
  - New optional per-product path overrides under `NonNodeData.SharePoint`
    and `NonNodeData.OOS`: `SourcePath`, `DestinationPath`, and a
    `Subfolders = @{ Binaries; LanguagePack; CumulativeUpdate }` hashtable.
    All keys are optional; defaults preserve the previous layout
    (`<SourcePath>\<SPS|OOS>` &rarr;
    `<Drives.Data>\SoftwarePackages\<SPS|OOS>\{BIN,LP,CU}`). Lets
    customers point at non-standard file hierarchies without forking the
    configuration script.
  - New `Resolve-ProductPaths` helper (placed alongside `Get-CertThumbprint`)
    centralises source/destination/sub-folder resolution for SharePoint and
    Office Online Server.
- `scripts/sql/CfgAppSql.psd1` / `scripts/sql/CfgAppSql.ps1`
  - New optional `NonNodeData.SQL.SourcePath` and `NonNodeData.SQL.DestinationPath`
    overrides. SQL doesn't use sub-folders (`setup.exe` is expected at the
    root of `DestinationPath`), so the overrides are resolved with inline
    fallbacks instead of `Resolve-ProductPaths`.
- `scripts/sps/CfgAppSps.psd1` / `scripts/sps/CfgAppSps.ps1`
  - New optional `NonNodeData.SharePoint.ManagedAccounts` array (defaults
    to `@('FARM', 'IISAPP', 'SEARCH')` when omitted) drives the
    `SPManagedAccount` allowlist. Adding a new SharePoint service
    account no longer requires editing the configuration script &mdash;
    just extend the array in the .psd1.
- `scripts/test/ConfigData.Tests.ps1` / `scripts/test/Invoke-ConfigDataTest.ps1`
  - New Pester v5 pre-flight test suite that validates a ConfigurationData
    .psd1 (SPS, OOS, SQL) and cross-references the companion `Secrets.psd1`
    **before** any MOF is compiled. Catches typos in product keys, missing
    or duplicate node names, certificate-name mismatches between
    `WebApplications[*].CertName` / `OOS.CertFriendlyName` and
    `ADC.certificates`, `SharePoint.ManagedAccounts` entries that don't
    exist in `Secrets.psd1`, malformed language-pack locales, out-of-range
    ports, and (when `-SkipFilesystem` is not specified) the reachability
    of source shares, `.cer` / `.pfx` files, `setup.exe`, language-pack
    sub-folders, and CU packages. Uses the same `Resolve-ProductPaths`
    defaults the configuration script uses at compile time so source
    layouts overridden via the new `SourcePath` / `Subfolders` keys are
    validated against their real resolved location.
  - `Invoke-ConfigDataTest.ps1` wraps `Invoke-Pester` with a Pester
    container, requires Pester &ge; 5.0.0, and exits with code 1 on any
    failure so it can be wired into CI or a pre-MOF gate.
- `wiki/Configuration.md`
  - Documents the new `SharePoint.LanguagePacks` key, the per-product path
    overrides for SharePoint and OOS (with a table of defaults), the
    rooted-vs-relative resolution for `SharePoint.UberCumulativeUpdate` and
    `OOS.CUFileName`, the SQL `SourcePath` / `DestinationPath` overrides,
    and the `SharePoint.ManagedAccounts` allowlist override.
  - New **Validating your ConfigurationData** section that documents how
    to run `scripts/test/Invoke-ConfigDataTest.ps1`, the full list of
    checks (file integrity, AllNodes uniqueness, drives, product key,
    ports, certificates, managed accounts, language packs, filesystem
    reachability), the `-SkipFilesystem` workstation shortcut, and the
    Pester &ge; 5.0.0 prerequisite with the matching `Install-Module`
    one-liner.
- `wiki/Getting-Started.md`
  - Lists Pester &ge; 5.0.0 as an authoring-host prerequisite (with the
    `Install-Module` command) and adds a new workflow step — _Validate
    your ConfigurationData_ — between _Customise CfgAppSps.psd1_ and
    _Compile and apply_, recommending `Invoke-ConfigDataTest.ps1` as a
    pre-MOF gate.
- `wiki/Configuration.md`
  - New **Reading the output** sub-section under _Validating your
    ConfigurationData_ documenting the Pester v5 status glyphs
    (`[+]` Passed, `[-]` Failed, `[!]` **Skipped &mdash; not a failure**)
    and showing the wrapper's new `N of M test(s) passed; K skipped`
    summary so a healthy run with gated-off sections no longer looks
    misleadingly green.

### Changed

- `scripts/sps/CfgAppSps.ps1`
  - SPS Node block: the install-time references to
    `prerequisiteinstaller.exe`, the `SPInstall` binary directory, the
    Language Pack binary directories, and the `SPProductUpdate` setup file
    are now built from the resolved `$spPaths` instead of hard-coded
    `\BIN`, `\LP\<locale>`, and `\CU` literals.
  - OOS Node block: `OfficeOnlineServerInstall.Path`,
    `OfficeOnlineServerInstallLanguagePack.BinaryDir`, and
    `OfficeOnlineServerProductUpdate.SetupFile` are now built from the
    resolved `$oosPaths` (with the OOS locale still pinned to `Fr-fr`).
  - `SharePoint.UberCumulativeUpdate` and `OOS.CUFileName` may now be
    either a fully-qualified path (used as-is, backward compatible) or a
    relative path resolved under
    `<DestinationPath>\<Subfolders.CumulativeUpdate>`. Detection uses
    `[System.IO.Path]::IsPathRooted` so existing absolute values keep
    working without change.
- `scripts/test/Invoke-ConfigDataTest.ps1`
  - Final summary now surfaces Pester's `SkippedCount` so a run with
    gated-off sections no longer prints a misleading `All N test(s)
    passed`. Healthy runs print `N of M test(s) passed; K skipped
    (sections not present in this config or filesystem checks disabled)`;
    failure runs additionally report passed / skipped / total counts.
    Exit code semantics are unchanged (`0` on success, `1` on any
    failure).
- `scripts/test/ConfigData.Tests.ps1`
  - `SharePoint.LanguagePacks` diagnostics: each entry is classified
    ahead of the locale-code regex so non-string entries fail with a
    readable test title (`<hashtable Name='fr-fr' -- expected a string>`,
    `<null -- expected a string; check for a stray comma in
    LanguagePacks>`, `<TypeName -- expected a string>`) plus a `-Because`
    hint pointing at the `foreach ($spLanguagePack in $spLanguagePacks)`
    contract in `CfgAppSps.ps1`. The filesystem `LP\<locale>\setup.exe`
    reachability test gets the same treatment.

### Fixed

- `scripts/sps/CfgAppSps.ps1`
  - `SPManagedAccount` filter no longer leaks unrelated Secrets entries
    into the SharePoint farm. The previous blacklist (excluded only
    `SQLSERVER`, `CONTENT`, `SUPERUSER`, `SUPEREADER`, `SETUP`) still
    registered `PULLSETUP` and `IISPULLAPP` &mdash; the DSC pull server's
    setup and IIS-app-pool accounts &mdash; as SharePoint Managed Accounts
    at the customer site. Replaced with an explicit allowlist
    (`FARM`, `IISAPP`, `SEARCH`) so any future addition to `Secrets.psd1`
    (PULL / SQL / OOS / monitoring / ...) stays out of the SPS MOF.

## [1.0.0]

### Added

- README.md
  - Add code_of_conduct.md badge
- Add CODE_OF_CONDUCT.md file
- Add Issue Templates files:
  - 1_bug_report.yml
  - 2_feature_request.yml
  - 3_documentation_request.yml
  - 4_improvement_request.yml
  - config.yml
- Add RELEASE-NOTES.md file
- Add CHANGELOG.md file
- Add CONTRIBUTING.md file
- Add release.yml file
- Add scripts folder with first version of SPSConfigKit
- Wiki Documentation in repository - Add :
  - wiki/Configuration.md
  - wiki/Getting-Started.md
  - wiki/Home.md
  - wiki/Usage.md
  - .github/workflows/wiki.yml
- `scripts/init/Initialize-DscNode.ps1` and `Initialize-DscNode.psd1`
  - Single-source-of-truth manifest for node prerequisites (drives, Chocolatey
    packages, pinned DSC module versions, document-encryption certificate).
  - Bootstraps a Windows node so the SharePoint DSC configuration compiles and
    applies cleanly (NuGet provider, pinned `Install-Module`, .pfx import into
    `Cert:\LocalMachine\My`, offline-aware skips).
- `scripts/init/Initialize-DscEncryption.ps1`
  - Generates the DSC document-encryption .cer/.pfx pair on the authoring host
    and drops it on the share consumed by `Initialize-DscNode.ps1`.
- `scripts/init/Initialize-SoftwarePackages.ps1` and `Initialize-SoftwarePackages.psd1`
  - Bootstraps the SMB share consumed by every node in the lab (typically
    `\\PDC1\SoftwarePackages`, backed by a configurable `Repository` root such
    as `F:\SoftwarePackages`). Designed to run **once**, on the file-share host.
  - Downloads every entry in the manifest (SQL Server 2022 Developer + CU,
    SharePoint Server SE + Language Pack + CU, the SharePoint
    prerequisites .NET Framework 4.8 and Visual C++ 2015–2019
    Redistributable, Office Online Server CU) to a per-package `Path`
    relative to the `Repository` root.
  - Uses Windows' native `Mount-DiskImage` / `Copy-Item -Recurse` /
    `Dismount-DiskImage` pipeline to expand ISOs — no 7-Zip or other
    external tool required, no overlap with `Initialize-DscNode.ps1`.
  - Outbound-internet detection skips download steps automatically when the
    host is offline; per-package failures are caught so one bad URL does
    not abort the whole run.
  - Idempotent: an optional `Marker` sentinel file per package
    (defaults to `setup.exe`) short-circuits re-extraction; already-downloaded
    payloads in `%TEMP%` are reused; the target directory is created on
    demand.
- `scripts/Secrets.psd1`
  - Centralised, opt-in credential loader. `serviceAccounts[*].IsAdAccount`
    controls whether the entry is an Active Directory account (default) or a
    container for non-AD secrets (DSRM password, PFX passwords, passphrases).

### Changed

- Standardised the four configuration scripts (`CfgAppPdc.ps1`, `CfgAppPull.ps1`,
  `CfgAppSql.ps1`, `CfgAppSps.ps1`) on a single template:
  - `#Requires -Version 5.1` + `#Requires -RunAsAdministrator`
  - Full comment-based help (`.SYNOPSIS`, `.DESCRIPTION`, `.PARAMETER`, `.EXAMPLE`)
  - `[CmdletBinding()]` + `[System.String] $OutputPath` parameter
  - Tail compile-progress logging (timestamped node list and MOF path)
  - Enriched `catch` block that surfaces the failing script, line, and message
  - MOF output directory honour-override pattern (CLI > parameter > script default)
- `scripts/sps/CfgAppSps.psd1` simplified and aligned with `scripts/Secrets.psd1`:
  - Flattened `NonNodeData.Services.*` into direct children (`SharePoint`, `OOS`,
    `IIS`, `SQLAlias`) — easier to read, fewer keystrokes in the scripts.
  - Renamed the four certificates with a `Cert` suffix
    (`DscPullCert`, `SharePointCert`, `OfficeOnlineCert`, `SQLServerCert`) so
    they match Secrets entries 1:1 and the per-cert PFX-password lookup pattern
    works without a translation table.
  - Added a `CertName` indirection field on each Web Application, decoupling
    the descriptive WebApp name from the cert / Secrets entry name.
  - Sample tenant rebranded to `contoso.com` / `CONTOSO\`, single-host
    farm topology with `https://sharepoint.contoso.com` as the lone web app.
- `scripts/sps/CfgAppSps.ps1` wired to the simplified `.psd1`:
  - Web Application cert lookup now resolves through `$spWebApp.CertName`
    instead of `$spWebApp.Name`.
  - SharePoint cert-import filter excludes the renamed `*Cert` entries
    (`OfficeOnlineCert`, `SQLServerCert`, `DscPullCert`).
  - OOS cert lookups updated to `OfficeOnlineCert`.
  - `$spManagedAccounts` rebuilt from an intermediate `$IsNotUserAccounts`
    variable so the upstream `IsAdAccount` filter handles container entries
    automatically; the inline exclude list only carries true exceptions.
- Per-certificate PFX password pattern adopted across PDC and SPS:
  - `CertificatePassword = (Get-Variable -Name $certificate.Name -ValueOnly)`
  - Each certificate is decrypted with its own password resolved from
    `Secrets.psd1`, removing the shared `$PFXCred` dependency.

### Fixed

- `scripts/sps/CfgAppSps.ps1`
  - Non-master SharePoint Node selector silently matched zero nodes when the
    `IsMaster` key was missing from a node. `$null -eq $false` is `$False` in
    PowerShell, so `$_.IsMaster -eq $false` filtered out everything. Replaced
    with `-not $_.IsMaster`, which is robust to either missing-key or
    explicit `$false`.
  - `NonNodeData.ADS.DomainName` (which did not exist) replaced by
    `NonNodeData.DomainName`, so the SharePoint nodes' `JoinDomain` block
    actually receives a non-null domain name.
  - `IsWACServer` typo replaced by `IsOOSServer` in the OOS JoinFarm selector.
  - Cleared cosmetic drift (lowercase cmdlet names, double-space `-Path`,
    `Throw` capitalisation, `PsDscRunAscredential` typo, orphan block
    comment, `$RequiredFeatures` casing).

### Documentation

- Refreshed all wiki pages (`Home.md`, `Getting-Started.md`,
  `Configuration.md`, `Usage.md`) to make the project scope explicit:
  SPSConfigKit is a **SharePoint Server Subscription Edition** installation
  and configuration kit driven by PowerShell DSC. The PDC, PULL, and SQL
  scripts are bundled **as reference examples only** to make the sample
  environment self-contained — they are not intended for production use.
