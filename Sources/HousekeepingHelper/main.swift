import HousekeepingCore

// Housekeeper's privileged helper. launchd starts it on demand (SMAppService daemon, installed only from
// Settings › General). Everything it does is in HousekeepingCore/Helper; see HelperDaemon.
HelperDaemon.run()
