# DSC resource blocks shared by CfgAppPdc, CfgAppPull, CfgAppSps, CfgAppSql and CfgAppSwm.
#
# This file is NOT a standalone script: each configuration dot-sources it inside its
# "For All servers" Node block (. $systemFirewallResources), so the resources below are
# declared in that Node block and keep their ids ([Script]SYSTEM_EnableFileAndPrinterSharing,
# [Script]SYSTEM_EnableRemoteEventLogManagement). Script resources are used because the rules
# are selected by display group, which the NetworkingDsc Firewall resource (one rule per
# resource, keyed by rule name) cannot do.

#Enable Windows Firewall File And Printer Sharing
Script SYSTEM_EnableFileAndPrinterSharing {
  GetScript  = { }
  TestScript = { return $null -ne (Get-NetFirewallRule -DisplayGroup 'File And Printer Sharing' -Enabled True -ErrorAction SilentlyContinue | Where-Object { $_.Profile -eq 'Domain' }) }
  SetScript  = { Set-NetFirewallRule -DisplayGroup 'File And Printer Sharing' -Enabled True -Profile Domain }
}
#Enable Windows Firewall Remote Event Log Management
Script SYSTEM_EnableRemoteEventLogManagement {
  GetScript  = { }
  TestScript = { return $null -ne (Get-NetFirewallRule -DisplayGroup 'Remote Event Log Management' -Enabled True -ErrorAction SilentlyContinue | Where-Object { $_.Profile -eq 'Any' }) }
  SetScript  = { Set-NetFirewallRule -DisplayGroup 'Remote Event Log Management' -Enabled True -Profile Any }
}
