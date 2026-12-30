"""Load the local Blueman applet plugin override."""
try:
    import blueman.plugins.applet as applet

    shim = "/home/mobe/.config/blueman-patch/shim/blueman/plugins/applet"
    if shim not in applet.__path__:
        applet.__path__.insert(0, shim)
except Exception:
    pass
