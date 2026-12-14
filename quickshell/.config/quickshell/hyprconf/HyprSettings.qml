pragma Singleton
import Quickshell
import QtQuick

// Shared state for the hypr config panel.
QtObject {
    // Where the hypr* configs live.
    readonly property string confDir: {
        const e = Quickshell.env("HYPR_CONFIG_DIR");
        if (e && e !== "") return e;
        return Quickshell.env("HOME") + "/.config/hypr";
    }

    // SDDM greeter wallpaper picks (the "toast" theme preset). The panel owns
    // this file; /usr/local/bin/sddm-toast-apply copies the images into
    // /usr/share/sddm/themes/silent before sddm.service starts.
    readonly property string greeterConf: {
        const e = Quickshell.env("SDDM_TOAST_CONF");
        if (e && e !== "") return e;
        return Quickshell.env("HOME") + "/.config/sddm-toast/wallpapers.conf";
    }

    // True while a native file dialog is open. The bar's fullscreen
    // catcher sits on the overlay layer above the dialog, so it must be
    // suspended or every click in the dialog closes the panel instead.
    property bool modalDialogOpen: false

    // Directory the wallpaper gallery starts in (kept for the session).
    property string wallpaperDir: Quickshell.env("HOME") + "/.config/backgrounds"

    // Wallpaper gallery popup state — host is the panel instance that
    // opened it (per monitor); galleryRow is the pick target (>= 0 is a
    // wallpaper row, -1 = every monitor + lock screen, -2 = lock screen,
    // -3 = SDDM greeter wallpaper).
    property bool galleryOpen: false
    property var galleryHost: null
    property int galleryRow: -1
    property string galleryPicked: ""
}
