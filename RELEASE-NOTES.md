# SPSConfigKit - Release Notes

## [1.11.0] - 2026-12-03

This release makes the kit easier to validate and to operate. New Pester tests run in the CI: DSC compilation tests
for every `Cfg*` configuration (`CfgAppSql`, `CfgAppSwm`, `CfgAppPull`, `CfgAppPdc`, `CfgAppSps`), the `scripts/init`
scripts and the compliance dashboard. New optional settings add SQL Agent schedules for the Maintenance Solution
jobs (`CfgAppSql`), an update path for the SharePoint Workflow Manager Client MSI (`CfgAppSps`, `CfgAppSwm`) and
tunable reboot sources on the PDC (`CfgAppPdc`). Duplicated `Script` resources are replaced by native DSC resources,
and the release archive now includes an offline HTML copy of the wiki (`scripts/docs/index.html`). Existing
`.psd1` files keep compiling: every new setting is optional.

### Upgrade notes

- **New DSC module `DnsServerDsc` 3.0.3**: `CfgAppPdc` now imports it for the DNS records. Install it on the PDC node
  (`scripts/init/Initialize-DscNode.ps1` does it from the updated `Initialize-DscNode.psd1`) and publish it to the pull
  server if the nodes get their modules from it.
- **Changed resource ids**: the firewall `Script` resources of the five configurations become `Firewall` resources
  named `SYSTEM_FileAndPrinterSharing_<rule>` and `SYSTEM_RemoteEventLogManagement_<rule>`, and a new check
  `SYSTEM_FirewallBuiltInRulesCheck` fails the apply if one of the 19 built-in rules is missing on a node. Recompile
  the MOFs before the next apply.
- **DNS A records of the PDC**: a changed `IPAddress` now adds the new record and leaves the old one in place; remove
  it by hand.
- The replaced resources are validated by compilation only, not yet by an apply on a real farm.

## Changelog

See the [change log](https://github.com/luigilink/SPSConfigKit/blob/v1.11.0/CHANGELOG.md)
for the full list of changes.
