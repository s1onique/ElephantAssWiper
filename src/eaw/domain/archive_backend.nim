## The archive backend vocabulary of Elephant Ass Wiper.
##
## The backend is a CONFIGURATION fact, and it decides which metrics the
## operator publishes. The native backend and a plugin based backend
## expose DIFFERENT metrics, so their readings are never interchangeable
## (M1-F08, W5).
##
## The vocabulary lives in its own module so that the observed cluster
## configuration and the typed telemetry can both use it without a
## circular dependency.

type
  ArchiveBackend* = enum
    ## The archive backend of a Cluster, as observed in its configuration.
    abDisabled
      ## No archive configuration at all.
    abNativeBarman
      ## The in-core Barman Cloud backend.
    abBarmanCloudPlugin
      ## The Barman Cloud CNPG-I plugin.
    abOtherPlugin
      ## Another archive plugin.
    abConflicting
      ## More than one archive backend is configured.
    abUnknown
      ## The configuration could not be read.

proc `$`*(backend: ArchiveBackend): string =
  ## The stable name of an archive backend.
  case backend
  of abDisabled: "ARCHIVE_DISABLED"
  of abNativeBarman: "NATIVE_BARMAN"
  of abBarmanCloudPlugin: "BARMAN_CLOUD_PLUGIN"
  of abOtherPlugin: "OTHER_PLUGIN"
  of abConflicting: "CONFLICTING_CONFIGURATION"
  of abUnknown: "UNKNOWN"
