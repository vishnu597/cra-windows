import CraPluginHostCore

// SwiftPM links Swift's runtime into every executable it builds on Windows, so the host's entry
// point is Swift and the host itself is C (CraPluginHostCore, on QuickJS).
_ = cra_plugin_host_main()
