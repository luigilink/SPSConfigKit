@{
  AllNodes    =
  @(
    @{
      NodeName                    = '*'
      PSDscAllowPlainTextPassword = $True
      PSDscAllowDomainUser        = $True
    }
    @{
      NodeName     = 'APP1'
      IsMaster     = $true
      CacheSize    = 2048
      IsSPSServer  = $True
      SPVersion    = 'SE'
      IsSPSSingle  = $False
      #MinRole Valid: "ApplicationWithSearch","Custom","DistributedCache","Search","SingleServerFarm","WebFrontEnd","WebFrontEndWithDistributedCache"
      SPServerRole = 'Application'
      LocalAdmins  = @('CONTOSO\svcspssetup', 'CONTOSO\svcspsfarm', 'CONTOSO\svcspsearch')
    }
    @{
      NodeName     = 'WFE1'
      IsAFCache    = $true
      CacheSize    = 2048
      IsSPSServer  = $True
      SPVersion    = 'SE'
      IsSPSSingle  = $False
      #MinRole Valid: "ApplicationWithSearch","Custom","DistributedCache","Search","SingleServerFarm","WebFrontEnd","WebFrontEndWithDistributedCache"
      SPServerRole = 'WebFrontEndWithDistributedCache'
      LocalAdmins  = @('CONTOSO\svcspssetup', 'CONTOSO\svcspsfarm')
    }
    @{
      NodeName     = 'SCH1'
      IsSPSServer  = $True
      SPVersion    = 'SE'
      IsSPSSingle  = $False
      #MinRole Valid: "ApplicationWithSearch","Custom","DistributedCache","Search","SingleServerFarm","WebFrontEnd","WebFrontEndWithDistributedCache"
      SPServerRole = 'Search'
      IsSrcAdmin   = $True
      IsSrcCrawl   = $True
      IsCntProc    = $True
      IsSrcAnalyt  = $True
      IsSrcQuery   = $True
      IsIndexPart  = $True
      LocalAdmins  = @('CONTOSO\svcspssetup', 'CONTOSO\svcspsfarm', 'CONTOSO\svcspsearch')
    }
    # --- Alternative: 2-server farm (combined Application + Search node) ------------------
    # On a small farm without a dedicated Search node, host the search components on the
    # Application master by giving it the 'ApplicationWithSearch' MinRole and the six Is*
    # component flags. The Search topology accepts this combined role, so all components are
    # provisioned on that single node. In that layout you keep only two SharePoint nodes
    # (this one + a WebFrontEndWithDistributedCache) and drop the dedicated 'SCH1' node above:
    #
    # @{
    #   NodeName     = 'APP1'
    #   IsMaster     = $true
    #   CacheSize    = 2048
    #   IsSPSServer  = $True
    #   SPVersion    = 'SE'
    #   IsSPSSingle  = $False
    #   SPServerRole = 'ApplicationWithSearch'
    #   IsSrcAdmin   = $True
    #   IsSrcCrawl   = $True
    #   IsCntProc    = $True
    #   IsSrcAnalyt  = $True
    #   IsSrcQuery   = $True
    #   IsIndexPart  = $True
    #   LocalAdmins  = @('CONTOSO\svcspssetup', 'CONTOSO\svcspsfarm', 'CONTOSO\svcspsearch')
    # }
    # -------------------------------------------------------------------------------------
    @{
      NodeName    = 'OOS1'
      IsMaster    = $True
      IsOOSServer = $True
      IsOOSSingle = $True
      LocalAdmins = @('CONTOSO\svcspssetup')
    }
  )
  NonNodeData = @{
    # Single share root — host the SoftwarePackages share on a MEMBER server
    # (e.g. the pull server), NOT on a domain controller: a node already has a
    # machine session to the DC, and Windows refuses a second identity to the same
    # server, so a share on the DC fails at apply with "Access is denied".
    # The certificate paths below are derived from this by CfgAppSps.ps1
    # (SourcePath + CerFileName / PfxFileName), so the host is defined only here.
    SourcePath  = '\\PULL\Softwarepackages'
    DomainName  = 'contoso.com'
    # Set to $false when the customer manages storage themselves. Default $true.
    ManageDisks = $true
    # Data disks, initialised by scripts/init/Initialize-DscDisks.ps1 (keyed by disk Number).
    # Drives.{Data,Logs} letters consumed elsewhere are DERIVED from this by Type.
    # NOTE: disk numbers are environment-specific. These defaults match a VM with
    #   NO temp disk (0=OS, 1=Data, 2=Logs) — the SharePoint VM sizes used here.
    #   An Azure VM WITH a temp disk shifts to 0=OS, 1=<temp>, 2=Data, 3=Logs (as
    #   the PDC/PULL/SQL samples use) — adjust Id to match 'Get-Disk'.
    Disks       = @(
      @{ Id = '0'; Letter = 'C'; Type = 'OS'  ; FSLabel = 'SYSTEM'; AllocationUnitSize = 4KB   }
      @{ Id = '1'; Letter = 'F'; Type = 'Data'; FSLabel = 'DATA'  ; AllocationUnitSize = 4KB   }
      @{ Id = '2'; Letter = 'G'; Type = 'Logs'; FSLabel = 'LOGS'  ; AllocationUnitSize = 4KB   }
    )
    ADC         = @{
      certificates = @(
        @{
          Name         = 'DscPullCert'
          FriendlyName = 'DSCPull'
          CerFileName  = 'DscPull.cer'
          PfxFileName  = 'DscPull.pfx'
        }
        @{
          Name         = 'SharePointCert'
          FriendlyName = 'SharePoint'
          CerFileName  = 'SharePoint.cer'
          PfxFileName  = 'SharePoint.pfx'
        }
        @{
          Name         = 'SharePointAdminCert'
          FriendlyName = 'SharePointAdmin'
          CerFileName  = 'SharePointAdmin.cer'
          PfxFileName  = 'SharePointAdmin.pfx'
        }
        @{
          Name         = 'OfficeOnlineCert'
          FriendlyName = 'OOSCertSSL'
          CerFileName  = 'OfficeOnline.cer'
          PfxFileName  = 'OfficeOnline.pfx'
        }
        @{
          Name         = 'SQLServerCert'
          FriendlyName = 'SQLCertSSL'
          CerFileName  = 'SQLServer.cer'
          PfxFileName  = 'SQLServer.pfx'
        }
      )
    }
    # SQL Server connection encryption. Must stay in sync with CfgAppSql.psd1's
    # NonNodeData.SQL block: when the SQL tier forces encryption (ForceEncryption), the
    # traffic is encrypted regardless of the level below, and SharePoint imports the SQL
    # certificate (CertificateName, an ADC.certificates entry) into LocalMachine\Root so it
    # trusts the SQL TLS chain. Set both sides to $false together to disable encryption.
    #
    # DatabaseConnectionEncryption is applied to the SPFarm resource (SharePoint SE 25H1+):
    #   Optional  - encrypts without validating the SQL certificate (default; robust with a
    #               SQL alias and applies on both new and existing farms).
    #   Mandatory - encrypts AND validates the certificate chain + host name.
    #   Strict    - as Mandatory over TDS 8.0; requires SQL Server 2022+.
    # NOTE 1: DatabaseConnectionEncryption is honoured only when the configuration database
    #   is first created / joined. On an already-joined farm SPFarm ignores changes to it,
    #   so raising the level on an existing farm has no effect (rebuild to change it).
    # NOTE 2: Mandatory / Strict validate the certificate against the connection name. This
    #   kit connects through a SQL alias (SQLAlias below), which does not match the SQL
    #   certificate SAN (sql1 / sql1.<domain>). For Mandatory / Strict you MUST set
    #   DatabaseServerCertificateHostName to a name present in that SAN, or farm creation
    #   fails certificate validation.
    SQL        = @{
      ForceEncryption              = $true
      CertificateName              = 'SQLServerCert'
      DatabaseConnectionEncryption = 'Optional'
      # Required for Mandatory / Strict; must match the SQL certificate SAN (e.g. the SQL
      # server FQDN), not the SQL alias. Ignored for the default 'Optional' level.
      # DatabaseServerCertificateHostName = 'sql1.contoso.com'
    }
    SQLAlias   = @(
      @{
        Name         = 'ADMIN'
        ServerAlias  = 'SINGLE-ADM-SPSSQL'
        ServerName   = 'SQL1'
        InstanceName = 'MSSQLSERVER'
        Port         = 1433
      }
      @{
        Name         = 'SEARCH'
        ServerAlias  = 'SINGLE-SCH-SPSSQL'
        ServerName   = 'SQL1'
        InstanceName = 'MSSQLSERVER'
        Port         = 1433
      }
      @{
        Name         = 'SERVICES'
        ServerAlias  = 'SINGLE-SVC-SPSSQL'
        ServerName   = 'SQL1'
        InstanceName = 'MSSQLSERVER'
        Port         = 1433
      }
      @{
        Name         = 'CONTENT'
        ServerAlias  = 'SINGLE-WEB-SPSSQL'
        ServerName   = 'SQL1'
        InstanceName = 'MSSQLSERVER'
        Port         = 1433
      }
    )
    IIS        = @{
      LogFolder     = 'LOGS\IIS'
      httpErrFolder = 'LOGS\HTTPERR'
    }
    OOS        = @{
      AllServers                  = @('OOS1')
      # Optional installation-media path overrides. When omitted the script falls back to:
      #   SourcePath      = <NonNodeData.SourcePath>\OOS
      #   DestinationPath = <Drives.Data>\SoftwarePackages\OOS
      # Each Subfolders entry is also optional and defaults to BIN / LP / CU respectively.
      # CUFileName may be a filename (resolved relative to <DestinationPath>\<Subfolders.CumulativeUpdate>)
      # or an absolute path (used as-is).
      # SourcePath                  = '\\PULL\Softwarepackages\OOS'
      # DestinationPath             = 'F:\SoftwarePackages\OOS'
      # Subfolders                  = @{ Binaries = 'BIN'; LanguagePack = 'LP'; CumulativeUpdate = 'CU' }
      CUFileName                  = 'wacserver2019-kb5002871-fullfile-x64-glb.exe'
      URL                         = 'oosweb.contoso.com'
      CertFriendlyName            = 'OOSCertSSL'
      LogLocation                 = 'LOGS\OOS'
      CacheLocation               = 'OOS\Cache'
      RenderingLocalCacheLocation = 'OOS\RenderingCache'
    }
    SharePoint = @{
      # Replace with your own SharePoint Server SE product key (format: XXXXX-XXXXX-XXXXX-XXXXX-XXXXX).
      # DO NOT commit a real key — keep this placeholder in source control.
      ProductKey                = 'XXXXX-XXXXX-XXXXX-XXXXX-XXXXX'
      DiagnosticLogs            = 'LOGS\SPS'
      UsageLogs                 = 'LOGS\USAGE'
      # Optional installation-media path overrides for customers whose file hierarchy
      # differs from the kit's defaults. When omitted the script falls back to:
      #   SourcePath      = <NonNodeData.SourcePath>\SPS
      #   DestinationPath = <Drives.Data>\SoftwarePackages\SPS
      # Each Subfolders entry is also optional and defaults to BIN / LP / CU respectively.
      # SourcePath                = '\\PULL\Softwarepackages\SPS'
      # DestinationPath           = 'F:\SoftwarePackages\SPS'
      # Subfolders                = @{ Binaries = 'BIN'; LanguagePack = 'LP'; CumulativeUpdate = 'CU' }
      # Optional list of SharePoint Language Pack locale codes to install (e.g. @('fr-fr','es-es','de-de')).
      # Each entry must match a sub-folder under <DestinationPath>\<Subfolders.LanguagePack>\ that
      # contains the corresponding setup.exe. Leave empty (@()) or omit to skip language pack installation.
      # Reference: https://learn.microsoft.com/en-us/sharepoint/install/install-or-uninstall-language-packs-subscription
      LanguagePacks             = @('fr-fr')
      # CU package: either an absolute path (used as-is, current default) or a relative path
      # resolved under <DestinationPath>\<Subfolders.CumulativeUpdate>.
      UberCumulativeUpdate      = '\\PULL\Softwarepackages\SPS\CU\uber-subscription-kb5002863-fullfile-x64-glb.exe'
      FarmConfigDatabaseName    = 'DSPS_Admin_Config'
      AdminContentDatabaseName  = 'DSPS_Admin_Content'
      # Central Administration is served over HTTPS on a vanity URL. The port must match the
      # URL scheme (443 for https). CentralAdministrationUrl requires a matching certificate
      # whose SAN covers the host (SharePointAdminCert, imported below) and a DNS record for
      # the host pointing at the Central Admin node (published by CfgAppPdc). Leave
      # CentralAdministrationUrl empty/absent to keep Central Admin on plain HTTP at the port.
      CentralAdministrationPort = '443'
      CentralAdministrationUrl  = 'https://sharepoint-admin.contoso.com'
      MailSettings              = @{
        SMTPServer     = 'smtp.contoso.com'
        FromAddress    = 'noreply@contoso.com'
        ReplyToAddress = 'noreply@contoso.com'
        CharacterSet   = '65001'
      }
      ServiceAppPoolName        = 'SharePointServiceApplications'
      # SharePoint 2013 workflows: installs the Workflow Manager Client on every SharePoint server and registers the
      # farm of the SWM server (CfgAppSwm). Disabled by default; see the wiki before enabling it.
      Workflow                  = @{
        Enabled         = $false
        ServerName      = 'SWM1'
        HostUri         = 'https://sharepoint-workflow.contoso.com:12290'
        SiteUrl         = 'https://sharepoint.contoso.com'
        AllowOAuthHttp  = $false
        ClientFileName  = 'sharepointworkflowmanagerclient_x64.msi'
        ClientProductId = '{CE257EBF-44F7-4CDD-8AB5-08DDE86FE024}'
        # Optional. When moving to a newer client MSI, set ClientFileName / ClientProductId to the new MSI and list the
        # ProductId of every client version to remove here: it is uninstalled before the new one is installed.
        # Remove the entries once every server is updated. See the wiki (Updating the Workflow Manager Client).
        # ClientPreviousProductIds = @('{00000000-0000-0000-0000-000000000000}')
      }
      # Optional allowlist of Secrets.psd1 account names that SharePoint owns as Managed Accounts.
      # Defaults to @('FARM', 'IISAPP', 'SEARCH') when omitted (the historical set). Add an entry
      # here when a new SharePoint Managed Account is introduced (e.g. a dedicated Workflow or
      # Custom Service Application service account). Accounts not listed here are NOT registered
      # as SPManagedAccount resources, which keeps unrelated entries (PULLSETUP, IISPULLAPP, SQL,
      # OOS, monitoring, ...) out of the SPS MOF.
      ManagedAccounts           = @('FARM', 'IISAPP', 'SEARCH')
      # Optional: Edge Integrated Windows Auth allowlist
      # (HKLM\SOFTWARE\Policies\Microsoft\Edge\AuthServerAllowlist). This is a browser policy,
      # normally owned centrally by GPO / Intune — omit this block to let your domain policy
      # manage it. Provide it with Enabled = $true only if you want the kit to write the key on
      # every SharePoint node. Hosts is optional; when omitted it defaults to *<DomainName>*
      # (every host in the domain). The kit writes the value with Force so it overwrites an
      # existing (e.g. GPO-set) value.
      # EdgeAuthAllowlist         = @{
      #   Enabled = $true
      #   Hosts   = @('*.contoso.com')
      # }
      WebApplications           = @(
        @{
          Name            = 'SharePoint'
          ApplicationPool = 'PAMYSITE'
          Path            = 'C:\InetPub\wwwRoot\wss\virtualDirectories\SharePoint'
          ContentDBName   = 'DSPS_CONTENT_MySite'
          Url             = 'https://sharepoint.contoso.com'
          HostHeader      = 'sharepoint.contoso.com'
          Port            = 443
          CertName        = 'SharePointCert'
          # Authentication of the Default zone: 'NTLM' (the default when omitted) or 'Kerberos'. Kerberos is
          # opt-in: set it here AND on the same web application of CfgAppPdc.psd1 (NonNodeData.WebApplications),
          # which registers the HTTP/<host> SPNs on the IISAPP account and needs an A record for the host.
          # Apply CfgAppPdc first. See wiki/Configuration.md (Kerberos web applications) before enabling it.
          Authentication  = 'NTLM'
          ManagedPath     = @(
            @{
              Name        = 'Search'
              Explicit    = $true
              HostHeader  = $false
              RelativeUrl = 'search'
            }
          )
          Sites           = @(
            @{
              Name            = 'MySiteHost'
              Url             = 'https://sharepoint.contoso.com'
              Template        = 'SPSMSITEHOST#0'
              Language        = 1033
              ContentDatabase = 'DSPS_CONTENT_MySite'
            }
            @{
              Name            = 'SearchCenter'
              Url             = 'https://sharepoint.contoso.com/search'
              Template        = 'SRCHCEN#0'
              Language        = 1033
              ContentDatabase = 'DSPS_CONTENT_SearchCenter'
            }
            @{
              Name            = 'AppsCatalog'
              Url             = 'https://sharepoint.contoso.com/sites/apps'
              Template        = 'APPCATALOG#0'
              Language        = 1033
              ContentDatabase = 'DSPS_CONTENT_AppsCatalog'
            }
            # Sample content sites (each in its own content database) so a freshly built
            # farm has usable matter to browse/demo. STS#3 = modern team site (no M365
            # group); SITEPAGEPUBLISHING#0 = communication site. Remove or adjust freely.
            @{
              Name            = 'ProjectManagement'
              Url             = 'https://sharepoint.contoso.com/sites/projectmanagement'
              Template        = 'STS#3'
              Language        = 1033
              ContentDatabase = 'DSPS_CONTENT_ProjectManagement'
            }
            @{
              Name            = 'SalesTeam'
              Url             = 'https://sharepoint.contoso.com/sites/salesteam'
              Template        = 'STS#3'
              Language        = 1033
              ContentDatabase = 'DSPS_CONTENT_SalesTeam'
            }
            @{
              Name            = 'HumanResources'
              Url             = 'https://sharepoint.contoso.com/sites/humanresources'
              Template        = 'SITEPAGEPUBLISHING#0'
              Language        = 1033
              ContentDatabase = 'DSPS_CONTENT_HumanResources'
            }
            @{
              Name            = 'ITServices'
              Url             = 'https://sharepoint.contoso.com/sites/itservices'
              Template        = 'SITEPAGEPUBLISHING#0'
              Language        = 1033
              ContentDatabase = 'DSPS_CONTENT_ITServices'
            }
            @{
              Name            = 'Communications'
              Url             = 'https://sharepoint.contoso.com/sites/communications'
              Template        = 'SITEPAGEPUBLISHING#0'
              Language        = 1033
              ContentDatabase = 'DSPS_CONTENT_Communications'
            }
          )
        }
      )
      Services                  = @{
        StateService                = @{
          Name         = 'SVCStateService'
          DatabaseName = 'DSPS_SVC_StateService'
        }
        SessionState                = @{
          Name         = 'SVCSessionState'
          DatabaseName = 'DSPS_SVC_SessionState'
        }
        UsageService                = @{
          Name         = 'SVCUsageService'
          DatabaseName = 'DSPS_SVC_UsageService'
        }
        SearchService               = @{
          Name            = 'SVCSearchService'
          DatabaseName    = 'DSPS_SCH_SearchService'
          SearchCenterUrl = 'https://sharepoint.contoso.com/search'
          # First search index partition directory. Resolved at compile time as
          # <Drives.Data>\<Topology.FirstPartitionDirectory> (e.g. F:\OfficeServer\Index)
          # and fed to SPSearchTopology.FirstPartitionDirectory. Keep it on the data
          # drive, NOT the system drive, so the index doesn't fill C:.
          Topology        = @{
            FirstPartitionDirectory = 'OfficeServer\Index'
          }
          ContentSources  =
          @{
            LocalSharePointsites =
            @{
              ContinuousCrawl = $true
              Name            = 'Local SharePoint sites'
              StartAddresses  = @('https://sharepoint.contoso.com')
            }
            SharePointProfile    =
            @{
              ContinuousCrawl = $false
              Name            = 'SharePoint Profiles'
              StartAddresses  = @('sps3s://sharepoint.contoso.com')
            }
          }
        }
        UserProfile                 = @{
          Name               = 'SVCUserProfileService'
          ProfileDBName      = 'DSPS_SVC_UserProfile_Profile'
          SocialDBName       = 'DSPS_SVC_UserProfile_Social'
          SyncDBName         = 'DSPS_SVC_UserProfile_Sync'
          MySiteHostLocation = 'https://sharepoint.contoso.com'
          # Optional AD Import synchronization connection. Remove the whole
          # SyncConnection block to skip it (no connection is then provisioned).
          # SharePoint SE forces the connection name to the forest with dots as
          # dashes (e.g. contoso-com) and does not reconcile excluded OUs, so neither
          # is exposed here — scope the import with IncludedOUs.
          SyncConnection     = @{
            Forest      = 'contoso.com'                   # AD forest to import from
            SyncAccount = 'ADSYNC'                        # Secrets account -> import credential
            IncludedOUs = @('OU=INT,DC=contoso,DC=com')   # OUs holding the users to import
          }
        }
        # Optional My Site provisioning. Remove the whole MySite block to skip it
        # (no quota template or personal-site content databases are then created).
        # The number of content databases is computed as the larger of the storage-based
        # count ceil(UserCount * QuotaMaxMB / (MaxDBSizeGB * 1024)) and the site-capacity
        # count ceil(UserCount / MaximumSiteCount). Set any of NumberOfDatabases /
        # MaximumSiteCount / WarningSiteCount to override the computed value. WebAppUrl is
        # the My Site host web application (must match a WebApplications entry Url).
        MySite                      = @{
          WebAppUrl          = 'https://sharepoint.contoso.com'
          QuotaTemplateName  = 'MySite'
          DatabaseNamePrefix = 'DSPS_CONTENT_MySite_'
          UserCount          = 500     # number of users to size the personal-site DBs for
          QuotaMaxMB         = 2048    # storage quota per My Site (MB)
          QuotaWarningMB     = 1843    # warning threshold (~90%)
          MaxDBSizeGB        = 100     # target content-DB size (supported limit is 200)
          # Optional overrides (uncomment to force; otherwise computed from the above):
          # NumberOfDatabases = 10
          # MaximumSiteCount  = 50
          # WarningSiteCount  = 45
        }
        ManagedMetadataService      = @{
          Name         = 'SVCManagedMetadataService'
          DatabaseName = 'DSPS_SVC_ManagedMetadataService'
        }
        AppManagementService        = @{
          Name          = 'SVCAppManagementService'
          DatabaseName  = 'DSPS_SVC_AppManagementService'
          AppCatalogUrl = 'https://sharepoint.contoso.com/sites/apps'
        }
        SubscriptionSettingsService = @{
          Name         = 'SVCSubscriptionSettingsService'
          DatabaseName = 'DSPS_SVC_SubscriptionSettingsService'
        }
      }
    }
  }
}
