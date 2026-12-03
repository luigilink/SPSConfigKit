# Usage

> [!IMPORTANT]
> The workflow below describes how to compile and apply the **SharePoint
> Server Subscription Edition** farm configuration shipped in
> `scripts/sps/CfgAppSps.ps1`. The PDC, PULL and SQL scripts under
> `scripts/pdc/`, `scripts/pull/`, and `scripts/sql/` follow the same
> commands but are **reference examples only** &mdash; substitute your own
> AD, pull-server, and SQL provisioning tooling in production.

## Overview

The end-to-end flow is:

1. **Bootstrap every node** (once per node) with
   `scripts/init/Initialize-DscNode.ps1`.
2. **Compile** the MOFs on the authoring host with
   `scripts/sps/CfgAppSps.ps1`.
3. **Apply** the MOFs to each node using either:
   - `Start-DscConfiguration` (push), or
   - a DSC pull server with `Get-DscConfiguration` running under the LCM.
4. **Verify** with `Test-DscConfiguration` / `Get-DscConfigurationStatus`.

## Prerequisites checklist

- `scripts/Secrets.psd1` is filled in with real (or wrapped) credentials.
- `scripts/sps/CfgAppSps.psd1` describes your nodes, web app, SQL aliases,
  and search topology (see the [Configuration](./Configuration) page).
- The SoftwarePackages SMB share defined as `NonNodeData.SourcePath`
  (binaries, language packs, CUs, `.cer` / `.pfx`) is populated. The
  bundled `scripts/init/Initialize-SoftwarePackages.ps1` will fetch every
  entry listed in `Initialize-SoftwarePackages.psd1` for you &mdash; run it
  once on the file-share host.
- Every target node has been bootstrapped with
  `Initialize-DscNode.ps1` (modules pinned, document-encryption certificate
  imported into `Cert:\LocalMachine\My`).
- The setup account has read access to the share defined as
  `NonNodeData.SourcePath` (binaries, language packs, CUs, `.cer` / `.pfx`).
- CredSSP is enabled where the configuration requires it.

## 1. Bootstrap a node

Run on every SharePoint and Office Online Server target:

```powershell
# On the target node
.\scripts\init\Initialize-DscNode.ps1
```

To override the manifest path or supply the PFX password non-interactively:

```powershell
$pfxPwd = Read-Host 'PFX password' -AsSecureString
.\scripts\init\Initialize-DscNode.ps1 `
    -InputFile  'C:\Lab\Initialize-DscNode.psd1' `
    -PfxPassword $pfxPwd
```

The script installs Chocolatey + the listed packages, registers the NuGet
provider, installs every DSC module at its pinned version, and imports the
document-encryption `.pfx` into `Cert:\LocalMachine\My`. Internet-dependent
steps are skipped automatically on offline nodes.

## 2. Compile the SharePoint farm MOFs

On the authoring host (Windows PowerShell 5.1, RunAsAdministrator):

```powershell
cd .\scripts\sps
.\CfgAppSps.ps1
```

Default behaviour:

- Reads `CfgAppSps.psd1` from the script directory.
- Reads `..\Secrets.psd1` from the parent directory.
- Writes the MOF files (and checksums) to `.\MOF` next to the script.
- Logs the timestamped list of compiled nodes and the output path.

Override any of the three paths:

```powershell
.\CfgAppSps.ps1 `
    -inputFile   .\CfgAppSps.psd1 `
    -secretsFile ..\Secrets.psd1 `
    -OutputPath  C:\DSC\MOF\SPS
```

On success the output directory contains one `<NodeName>.mof` per node in
`AllNodes` (plus `<NodeName>.mof.checksum` if you publish to a pull
server).

### 2b. Verify the MOFs are encrypted (mandatory gate)

Before applying or publishing, confirm no credential was compiled in clear text:

```powershell
..\..\tests\Invoke-MofEncryptionTest.ps1 -MofPath .\MOF
```

> [!NOTE]
> The `tests/` folder is not part of the release zip (only `scripts/` is). Run the guard-rail from a clone of
> the repository, adjusting the relative path (here from `scripts\sps`).

The guard-rail exits `1` if any `Password` value is not a CMS-encrypted blob, or
if a credential-bearing MOF is missing the `ContentType="PasswordEncrypted"`
marker. If it fails, run `scripts\init\Initialize-DscEncryption.ps1`, import the
`.pfx` on every node, and recompile. See
[Securing Credentials](./Securing-Credentials) for details.

## 3. Apply the MOFs

### Option A &mdash; push with `Start-DscConfiguration`

From the authoring host (or a jump box that can reach every node):

First, apply each node's LCM meta-configuration so the LCM knows which
certificate to decrypt the encrypted MOF with (without this the apply fails with
*"The Local Configuration Manager is not configured with a certificate"*):

```powershell
Set-DscLocalConfigurationManager `
    -Path         C:\DSC\MOF\SPS `
    -ComputerName 'APP1', 'WFE1', 'SCH1', 'OOS1' `
    -Verbose
```

Then push the configuration itself:

```powershell
Start-DscConfiguration `
    -Path     C:\DSC\MOF\SPS `
    -ComputerName 'APP1', 'WFE1', 'SCH1', 'OOS1' `
    -Credential   (Get-Credential 'CONTOSO\svcspssetup') `
    -Wait `
    -Verbose `
    -Force
```

`-Wait -Verbose` streams every resource invocation so you see exactly which
SharePoint resource is configuring what. Drop `-Wait` to fire-and-forget
and poll later with `Get-DscConfigurationStatus`.

> **Host the `SoftwarePackages` share on a member server, not on a domain
> controller.** The DSC `File` resources copy the binaries from the share using
> the `svcspssetup` credential. Every node already has a machine session to the
> DC, and Windows refuses a second identity to the same server (*"Multiple
> connections to a server or shared resource by the same user ... are not
> allowed"*), so a share on the DC fails at apply with *"Access is denied"*. The
> pull server is a good host. Grant `svcspssetup` **Read** on the share and its
> NTFS path.

### Option B &mdash; pull from a DSC pull server

1. Stand up the pull server with `scripts/pull/CfgAppPull.ps1`, then run
   `scripts/pull/Set-SPSPullServerPermission.ps1`
   **once, elevated, on the pull server** (it auto-resolves the pull AppPool
   account from `Secrets.psd1`; override with `-AppPoolIdentity` if needed). That
   post-configuration step grants the pull-server AppPool identity write access to
   the DSC service folder so the ESENT repository (`Devices.edb`) can be created
   &mdash; without it, no reports are stored. See `scripts/pull/README.md` for the
   full pull workflow.
2. Publish the resource modules with `scripts/pull/Publish-SPSPullModules.ps1`
   (defaults to every pinned module in `Initialize-DscNode.psd1`). This packages
   each module as `<Name>_<Version>.zip` + checksum in the pull server's `Modules`
   folder so nodes can download the resources their MOF imports.
3. Publish the MOFs (and checksums) to the pull-server's
   `Configuration` folder. The sample pull server in `scripts/pull/`
   exposes `C:\Program Files\WindowsPowerShell\DscService\Configuration`.
4. Register every node's LCM against the pull server with
   `scripts/pull/CfgLcmPull.ps1` (pass `-UpdateNow` to pull immediately). The
   bootstrap step already imports the correct certificate, so registration
   succeeds out of the box.
5. The LCM downloads the MOF on its configured interval (default 30 min)
   and applies it, then reports status back &mdash; which you can watch with the
   [compliance dashboard](./Home) (`scripts/dashboard/SPSDscDashboard.ps1`).

> The reference `scripts/pull/CfgAppPull.ps1` is provided so the sample
> lab can stand up a pull server quickly. **Do not deploy it as-is in
> production** &mdash; use your organisation's pull-server pattern, secure
> the registration key, and front it with HTTPS + a hardened LCM
> registration metaconfiguration.

## 4. Verify

```powershell
# Quick pass / fail
Test-DscConfiguration -ComputerName 'APP1'

# Detailed report
Get-DscConfigurationStatus -ComputerName 'APP1' -All | Format-List
```

Combine with `Get-DscConfiguration` to see what the LCM currently
considers the "applied" state of each resource.

## Logging

- The compile script logs every step to the console (input file, secrets
  file, MOF output path, timestamped node list).
- `Start-DscConfiguration -Verbose` surfaces every resource invocation
  including the SharePoint cmdlets that get called under the hood.
- DSC's own event log lives at
  **Microsoft-Windows-DSC/Operational** on each node.

## Re-running the configuration

The compile + apply flow is idempotent:

- Re-running `CfgAppSps.ps1` regenerates the MOFs (and checksums) in
  place.
- Re-running `Start-DscConfiguration` re-evaluates every resource and only
  reconfigures what has drifted.

It is safe to run after every change to `Secrets.psd1`, `CfgAppSps.psd1`,
or after a SharePoint cumulative update lands on the share.

## Optional: SQL maintenance schedules

If you build the SQL server with `CfgAppSql` and `NonNodeData.SQL.InstallMaintenanceSolution = $true`,
the Ola Hallengren jobs exist but are not scheduled. To have them scheduled on a lab or a rebuildable VM:

1. Fill `NonNodeData.SQL.MaintenanceSolution.Schedules` in `CfgAppSql.psd1` (start from the commented
   example; the keys are described in [Configuration](Configuration)).
2. Check it with `Invoke-ConfigDataTest.ps1 -ConfigPath .\scripts\sql\CfgAppSql.psd1`, then compile and apply
   as usual.

Schedules are created once and never modified by DSC: a change made later in SQL Server Agent stays in place.

## Optional: updating the SharePoint Workflow Manager Client

The MSI `ProductId` of the SharePoint Workflow Manager Client changes with every version, so `MsiPackage` alone
cannot update an installed client: with the old `ProductId` in the configuration it sees the old client as installed
and does nothing. Microsoft documents the update path in the notes of each SharePoint Workflow Manager update
(for example [KB5002844](https://support.microsoft.com/en-us/servicing/office/update/april-14-2026-update-for-sharepoint-workflow-manager-kb5002844)):
**uninstall the old client, then install the new client** on every server of the Workflow Manager farm and of the
SharePoint farm, then install the update on the Workflow Manager servers and run **Upgrade Workflow Manager Farm**
in the Workflow Manager Configuration Wizard. The kit automates the client steps only.

> The kit has not verified this procedure on a real farm; it follows the Microsoft documentation above. Plan a
> maintenance window: SharePoint 2013 workflows are unavailable while the clients and the farm are updated.

1. Copy the new client MSI to `<SourcePath>\SWM\BIN` and read its `ProductCode` in the MSI `Property` table: this
   GUID is the value DSC calls `ProductId` (`ClientProductId` in `CfgAppSps.psd1`, `WorkflowClient.ProductId` in
   `CfgAppSwm.psd1`). The `ProductId` of the installed client is the current value of these settings.
2. In `CfgAppSps.psd1`, set `SharePoint.Workflow.ClientFileName` and `ClientProductId` to the new MSI and list the old
   `ProductId` in `ClientPreviousProductIds`. Do the same in `CfgAppSwm.psd1` with `SWM.WorkflowClient.FileName`,
   `ProductId` and `PreviousProductIds`. Each entry is uninstalled (`MsiPackage` with `Ensure = 'Absent'`) before the
   new client is installed; the compilation fails when an entry is not a `{GUID}` or equals the new `ProductId`.
3. Compile and apply `CfgAppSwm` on the SWM server, then install the Workflow Manager update on it, restart if asked
   and run **Upgrade Workflow Manager Farm**. These steps stay manual: the update is not an MSI and the farm upgrade
   is a wizard action.
4. Compile and apply `CfgAppSps` on the SharePoint servers. The farm registration (`SPWorkflowService`) is not
   refreshed: it only compares `HostUri`, which does not change with a client update.
5. When every server is updated, remove the `PreviousProductIds` entries. Leaving them is harmless (an uninstall of
   a product that is no longer installed does nothing) but they would uninstall that version again if it were
   ever re-installed.

Microsoft does not state an order between the SharePoint servers and the SWM server; the order above puts the SWM
server first because its update requires the new client. The SWM server installer (`WorkflowServer`) is not part of
this procedure.

## Optional: Kerberos web applications

By default the web applications use NTLM. To switch one to Kerberos (the keys, the prerequisites and the compile-time
checks are in [Configuration](Configuration#kerberos-web-applications-authentication)):

1. In `CfgAppPdc.psd1`, set `Authentication = 'Kerberos'` on the entry of `NonNodeData.WebApplications` (its
   `HostName` needs an A record in `DnsRecords`). Compile and apply `CfgAppPdc` **first**: it registers the SPNs on the
   `IISAPP` account.
2. Wait for the replication if the domain has several controllers, then set `Authentication = 'Kerberos'` on the same
   web application of `CfgAppSps.psd1`, recompile and apply the farm. Changing the authentication of the zone can
   restart the IIS site of the web application: do it in a maintenance window on a production farm.

**Validation.** The changes are checked by compilation only; validate them on the farm (the account is `svcspsiisapp`
and the host `sharepoint.contoso.com` in the sample):

```powershell
# On a domain-joined machine with the AD tools: both SPNs are on the IISAPP account, and no duplicate exists
setspn -L svcspsiisapp
setspn -X -F

# The host name resolves to an A record (no CNAME)
Resolve-DnsName sharepoint.contoso.com -Type CNAME -ErrorAction SilentlyContinue   # must return nothing
Resolve-DnsName sharepoint.contoso.com -Type A

# On the SharePoint master: the Default zone uses Kerberos (DisableKerberos is False)
Get-SPAuthenticationProvider -WebApplication https://sharepoint.contoso.com -Zone Default | Select-Object DisableKerberos

# On every SharePoint server: IIS decrypts the tickets with the application pool identity
Get-WebConfigurationProperty -PSPath 'MACHINE/WEBROOT/APPHOST' -Filter 'system.webServer/security/authentication/windowsAuthentication' -Name useAppPoolCredentials

# On a domain-joined client: purge the tickets, browse to the site with Edge, then look for the HTTP service ticket
klist purge
klist
```

`klist` must list a ticket for `HTTP/sharepoint.contoso.com`; without it the browser used NTLM. Typical causes: the
SPN is missing, on another account or duplicated (`setspn -X`), the host name is a CNAME, the site is neither in the
Edge `AuthServerAllowlist` nor in the Local intranet zone, or the clocks differ by more than 5 minutes. Repeated
authentication prompts or `401` errors with a ticket point to `useAppPoolCredentials` or to an SPN on the wrong
account. Then check the crawl, Office Online Server and the My Site host.

**Going back to NTLM.** Setting `Authentication = 'NTLM'` does not revert the zone (nothing is configured for NTLM).
On the SharePoint master:

```powershell
$webApp = 'https://sharepoint.contoso.com'
$provider = New-SPAuthenticationProvider -UseWindowsIntegratedAuthentication -DisableKerberos
Set-SPWebApplication -Identity $webApp -Zone Default -AuthenticationProvider $provider
```

Remove the SPNs with `setspn -D HTTP/sharepoint svcspsiisapp` and `setspn -D HTTP/sharepoint.contoso.com svcspsiisapp`
(the kit never removes an SPN), and set `Authentication = 'NTLM'` in both `.psd1` files so a later apply does not ask for
Kerberos again.

## Optional: the PDC and its reboots

`CfgAppPdc` (the lab / reference domain controller, applied in push mode) needs a restart at the first apply:

1. `ADDomain` promotes the server and requests the post-promotion reboot itself.
2. After the restart, the `PendingReboot` resource `RebootOnSignalFromCreateADForest` is a safety net: it requests
   a further reboot only when a reboot source is still pending, then `WaitForADDomain` waits for the domain
   controller to be ready before the rest of the configuration runs.

**Who performs the restart depends on the LCM.** The PDC is meant to keep the default LCM settings, where
`RebootNodeIfNeeded` is `$false`: the LCM only records that a reboot is required and the apply stops there (the
resources that depend on it are not applied yet). **Restart the PDC manually**, then run `Start-DscConfiguration`
again (or let the consistency check run) to finish the configuration. Expect this once on the first run and not
afterwards. Only when you have explicitly configured an active LCM with `RebootNodeIfNeeded = $true` does the node
restart by itself and resume the configuration.

Which sources `PendingReboot` honours is set by the optional `NonNodeData.ADS.PendingReboot` block of
`CfgAppPdc.psd1` (see [Configuration](Configuration)). By default it ignores `PendingFileRenameOperations`
(unrelated entries such as EdgeUpdate cleanup would flag a reboot on every consistency check) and honours
Component-Based Servicing, Windows Update and a pending computer rename. If the VM is patched by the platform
(for example Azure automatic patching) and its Windows Update reboot marker must not restart the PDC, set
`SkipWindowsUpdate = $true`.

**Recompile after updating the repository.** The MOF is what the LCM applies, so a `CfgAppPdc.ps1` copied to the
PDC before a fix still produces a MOF without it. To check that the MOF in use has the expected settings:

```powershell
Select-String -Path <MOF folder>\PDC1.mof -Pattern 'SkipPendingFileRename|SkipWindowsUpdate'
```

**If `Test-DscConfiguration` reports `[PendingReboot]RebootOnSignalFromCreateADForest` as not in desired state**,
find the source **before** restarting the machine, because the restart clears it:

```powershell
# One boolean per source, as the resource reads it
Invoke-DscResource -Name PendingReboot -ModuleName ComputerManagementDsc -Method Get -Property @{ Name = 'check' }

# Content of the file renames (the resource only counts the entries)
(Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -Name PendingFileRenameOperations -ErrorAction SilentlyContinue).PendingFileRenameOperations
```

`Get` returns `ComponentBasedServicing`, `WindowsUpdate`, `PendingFileRename`, `PendingComputerRename` and
`CcmClientSDK`; the one that is `True` (and not skipped) asked for the reboot.

## Error handling

- The compile script wraps everything in a `try { … } catch { … }` that
  surfaces the failing file, line number, and message before re-throwing
  &mdash; broken `.psd1` syntax or missing Secrets entries fail fast.
- `Start-DscConfiguration` failures show up in the DSC operational log;
  use `Get-DscConfigurationStatus -All` to walk the per-resource detail.

## Notes

- **Test in a non-production environment first.** SharePoint resources
  are powerful and several of them are not reversible (`SPFarm` create,
  `SPCertificate` import).
- The sample tenant uses `contoso.com` / `CONTOSO\`. Search and replace
  to your real domain before compiling.
- The sample farm is a single web application at
  `https://sharepoint.contoso.com` with three site collections. Add or
  remove WebApplications entries in `CfgAppSps.psd1` to match your
  topology &mdash; the `foreach ($spWebApp in $spWebApps)` loop in
  `CfgAppSps.ps1` iterates over whatever you provide.

## Support

For issues, feature requests, or documentation gaps, please open an issue
at <https://github.com/luigilink/SPSConfigKit/issues>.
