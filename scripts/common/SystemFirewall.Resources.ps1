# DSC resource blocks shared by CfgAppPdc, CfgAppPull, CfgAppSps, CfgAppSql and CfgAppSwm.
#
# This file is NOT a standalone script: each configuration dot-sources it inside its
# "For All servers" Node block (. $systemFirewallResources) and imports NetworkingDsc, so the
# Firewall resources below are declared in that Node block.
#
# The built-in rules of the "File and Printer Sharing" (profile Domain) and "Remote Event Log
# Management" (profile Any) groups are enabled one by one: the Firewall resource is keyed by rule
# name (locale-independent, unlike the display name) and cannot select a display group. The names
# come from Get-NetFirewallRule -DisplayGroup on Windows Server.
#
# The Firewall resource creates a rule that does not exist, with only the properties given here,
# i.e. an unrestricted inbound allow rule on the given profile. To make sure it only ever updates
# the built-in rules, every Firewall resource depends on SYSTEM_FirewallBuiltInRulesCheck, which
# fails (so the resources that depend on it are skipped) when one of the rules is missing.

$fileAndPrinterSharingRules = @(
  'FPS-ICMP4-ERQ-In', 'FPS-ICMP4-ERQ-Out', 'FPS-ICMP6-ERQ-In', 'FPS-ICMP6-ERQ-Out'
  'FPS-LLMNR-In-UDP', 'FPS-LLMNR-Out-UDP'
  'FPS-NB_Datagram-In-UDP', 'FPS-NB_Datagram-Out-UDP', 'FPS-NB_Name-In-UDP', 'FPS-NB_Name-Out-UDP'
  'FPS-NB_Session-In-TCP', 'FPS-NB_Session-Out-TCP'
  'FPS-RPCSS-In-TCP', 'FPS-SMB-In-TCP', 'FPS-SMB-Out-TCP', 'FPS-SpoolSvc-In-TCP'
)
$remoteEventLogManagementRules = @(
  'RemoteEventLogSvc-In-TCP', 'RemoteEventLogSvc-NP-In-TCP', 'RemoteEventLogSvc-RPCSS-In-TCP'
)

$firewallBuiltInRules = @($fileAndPrinterSharingRules) + @($remoteEventLogManagementRules)

#Fail, before any rule is created, when a built-in rule is missing on the node
Script SYSTEM_FirewallBuiltInRulesCheck {
  GetScript  = { return @{ Result = '' } }
  TestScript = { return @($using:firewallBuiltInRules | Where-Object { -not (Get-NetFirewallRule -Name $_ -ErrorAction SilentlyContinue) }).Count -eq 0 }
  SetScript  = {
    $missing = @($using:firewallBuiltInRules | Where-Object { -not (Get-NetFirewallRule -Name $_ -ErrorAction SilentlyContinue) })
    throw ('Built-in firewall rule(s) not found: ' + ($missing -join ', ') + '. They are not created by this configuration; the firewall resources are skipped.')
  }
}
#Enable Windows Firewall File And Printer Sharing
foreach ($ruleName in $fileAndPrinterSharingRules) {
  Firewall "SYSTEM_FileAndPrinterSharing_$ruleName" {
    DependsOn = '[Script]SYSTEM_FirewallBuiltInRulesCheck'
    Name      = $ruleName
    Enabled   = 'True'
    Profile   = 'Domain'
    Ensure    = 'Present'
  }
}
#Enable Windows Firewall Remote Event Log Management
foreach ($ruleName in $remoteEventLogManagementRules) {
  Firewall "SYSTEM_RemoteEventLogManagement_$ruleName" {
    DependsOn = '[Script]SYSTEM_FirewallBuiltInRulesCheck'
    Name      = $ruleName
    Enabled   = 'True'
    Profile   = 'Any'
    Ensure    = 'Present'
  }
}
