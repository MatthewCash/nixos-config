{ pkgsUnstable, inputs, system, ... }:

let
    plasmaVideoWallpaper = inputs.plasma-video-wallpaper.packages.${system}.default;

    deterministicTaskManager = pkgsUnstable.kdePackages.callPackage
        ./deterministic-task-manager/default.nix {};

    taskManagerOrderedAppIds = [
        # screen 1
        "org.mozilla.Thunderbird"
        "org.mozilla.Firefox.layout"
        "org.kde.dolphin"
        "org.kde.konsole"
        "org.mozilla.Firefox.floating"
        "org.prismlauncher.PrismLauncher"
        "com.mojang.minecraft"
        "steam"
        "korsa"
        # screen 2
        "org.mozilla.Firefox.transparent"
        "com.discord.vesktop.personal"
        "com.discord.vesktop.business"
        "korsa-dash"
        "guitar-rack"
        "channel-mixer"
    ];

    taskManagerConfig = {
        showOnlyCurrentScreen = true;
        taskMaxWidth = "Narrow";
        launchers = [];
        orderedAppIds = taskManagerOrderedAppIds;

        groupingStrategy = 0;
        sortingStrategy = 7;
    };

    wallpaperConfig = {
        plugin = "simplevideowallpaper";
        config.General.source = "file:///mnt/home/matthew/videos/toronto_wallpaper.mp4";
    };

in

{
    home.packages = with pkgsUnstable; [
        nixos-icons
        plasmaVideoWallpaper
        deterministicTaskManager
    ];

    programs.plasma = {
        workspace.wallpaperCustomPlugin = wallpaperConfig;
        kscreenlocker.appearance.wallpaperCustomPlugin = wallpaperConfig;

        panels = [
            {
                screen = 0;
                # Plasma 6.8 can report screen 0 while the new panel's view is
                # on the active output, making the initial assignment a no-op.
                extraSettings = ''
                    if (screenCount > 1) {
                        panel.screen = 1;
                        panel.screen = 0;
                    }
                '';
                location = "bottom";
                height = 40;
                widgets = [
                    {
                        name = "org.kde.plasma.kickoff";
                        config.General.icon = "nix-snowflake-white";
                    }
                    {
                        name = "org.kde.plasma.taskmanagerordered";
                        config.General = taskManagerConfig;
                    }
                    {
                        systemTray.items.hidden = [ "org.kde.merkuro.contact.applet" "Sunshine" ];
                    }
                    {
                        name = "org.kde.plasma.digitalclock";
                        config.Appearance = {
                            showSeconds = "Always";
                            showWeekNumbers = true;
                            dateFormat = "isoDate";

                            autoFontAndSize = false;
                            fontSize = 12;
                            fontStyleName = "Regular";
                            fontWeight = 400;
                        };
                    }
                ];
            }
            rec {
                screen = 1;
                location = "bottom";
                alignment = "left";
                height = 45;
                maxLength = 3840 / 2 + 4;
                minLength = maxLength;
                floating = true;
                hiding = "windowsgobelow";
                widgets = [
                    {
                        name = "org.kde.plasma.taskmanagerordered";
                        config.General = taskManagerConfig;
                    }
                    "org.kde.plasma.systemmonitor.cpucore"
                    "org.kde.plasma.systemmonitor.memory"
                ];
            }
        ];
    };
}
