{ config, lib, ... }:

let
    autoStartApps = [
        "org.mozilla.Thunderbird"
        "org.mozilla.Firefox.layout"
        "org.kde.dolphin"
        "org.kde.konsole"
        "org.mozilla.Firefox.floating"
        "prismlauncher-enderscale"
        "korsa"
        "guitar-rack"
        "korsa-dash"
        "channel-mixer"
        "looper"

        "org.mozilla.Firefox.transparent"
        "com.discord.vesktop.personal"
        "com.discord.vesktop.business"
    ];
in

{
    xdg.configFile = lib.listToAttrs (map (entry: {
        name = "autostart/${entry}.desktop";
        value = {
            force = true;
            source = config.lib.file.mkOutOfStoreSymlink "${config.home.profileDirectory}/share/applications/${entry}.desktop";
        };
    }) autoStartApps);
}
