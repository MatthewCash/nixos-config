{ config, inputs, lib, pkgsUnstable, persistenceHomePath, system, ... }:

let
    guitarRack = inputs.guitar-rack.packages.${system}.default;
    presetDir = "${config.xdg.configHome}/guitar-rack/presets";
    guitarixPresetDir = "${persistenceHomePath}${config.home.homeDirectory}/.config/guitarix/banks";
    python = pkgsUnstable.python3.withPackages (pythonPackages: with pythonPackages; [ evdev ]);
    denoiserNode = "guitar-rack-noise-repellent";
    denoiserSource = ./guitar-rack-noise-repellent;
    denoiserSettings = import (denoiserSource + "/settings.nix");
    denoiserState = pkgsUnstable.runCommand "guitar-rack-noise-repellent-state" {
        nativeBuildInputs = [ pkgsUnstable.python3 ];
    } ''
        mkdir -p "$out"
        cp ${denoiserSource}/manifest.ttl "$out/manifest.ttl"
        python ${denoiserSource}/build-state.py \
            < ${pkgsUnstable.writeText "noise-repellent-settings.json" (builtins.toJSON denoiserSettings)} \
            > "$out/state.ttl"
    '';
    denoiser = pkgsUnstable.writeShellApplication {
        name = denoiserNode;
        runtimeInputs = [ pkgsUnstable.jalv ];
        text = ''
            export LV2_PATH="${pkgsUnstable.noise-repellent}/lib/lv2"
            export LD_LIBRARY_PATH="${lib.makeLibraryPath [ pkgsUnstable.pipewire.jack ]}''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
            export PIPEWIRE_PROPS="node.autoconnect=false"

            # Both hosts load the same LV2 state, including the learned noise profile.
            if [ "''${1:-}" = "--headless" ]; then
                exec jalv -i -n ${denoiserNode} -x -l ${denoiserState}
            fi

            if systemctl --user is-active --quiet ${denoiserNode}.service; then
                echo "Stop ${denoiserNode}.service before opening the editor." >&2
                exit 1
            fi

            # The LV2 editor embeds via X11, including under Plasma Wayland.
            export GDK_BACKEND=x11
            exec jalv.gtk3 --jack-name=${denoiserNode} --exact-jack-name \
                --load=${denoiserState}
        '';
    };
    shifter = pkgsUnstable.writeShellApplication {
        name = "guitar-rack-shifter";
        runtimeInputs = [ python ];
        text = ''
            exec python ${./guitar-rack-shifter.py} "$@"
        '';
    };
    autolink = pkgsUnstable.writeShellApplication {
        name = "guitar-rack-autolink";
        runtimeInputs = with pkgsUnstable; [ gnugrep pipewire ];
        text = ''
            midi_source_pattern='^Midi-Bridge:SMK25V2: Bluetooth \(capture\)$'

            find_output() {
                pw-link --output | grep -E -m 1 "$1" || true
            }

            find_input() {
                pw-link --input | grep -E -m 1 "$1" || true
            }

            has_link() {
                pw-link --links "$1" "$2" | grep -Fx "  |-> $2" >/dev/null
            }

            link_ready() {
                has_link "$1" "$2" || pw-link --wait "$1" "$2" 2>/dev/null || has_link "$1" "$2"
            }

            ensure_link() {
                if [ -n "$1" ] && [ -n "$2" ]; then
                    link_ready "$1" "$2" || true
                fi
            }

            remove_link() {
                if has_link "$1" "$2"; then
                    pw-link --disconnect "$1" "$2" 2>/dev/null || true
                fi
            }

            ensure_links() {
                local guitar_in rack_in rack_out_l rack_out_r speaker_l speaker_r
                local noise_in noise_out midi_source midi_in
                guitar_in="$(find_output '^alsa_input\.usb-BurrBrown_from_Texas_Instruments_USB_AUDIO_CODEC-00\..*:capture_FR$')"
                rack_in="$(find_input '^guitar-rack-dsp:in_0$')"
                rack_out_l="$(find_output '^guitar-rack-dsp:out_0$')"
                rack_out_r="$(find_output '^guitar-rack-dsp:out_1$')"
                speaker_l="$(find_input '^alsa_output\.pci-0000_00_1f\.3\.analog-stereo:playback_FL$')"
                speaker_r="$(find_input '^alsa_output\.pci-0000_00_1f\.3\.analog-stereo:playback_FR$')"
                noise_in="$(find_input '^${denoiserNode}:audio_in_1$')"
                noise_out="$(find_output '^${denoiserNode}:audio_out_1$')"
                midi_source="$(find_output "$midi_source_pattern")"
                midi_in="$(find_input '^guitar-rack-dsp:midi_in_1$')"

                if [ -n "$guitar_in" ] && [ -n "$rack_in" ]; then
                    if [ -n "$noise_in" ] && [ -n "$noise_out" ] \
                        && link_ready "$guitar_in" "$noise_in" \
                        && link_ready "$noise_out" "$rack_in"; then
                        # Do not leave dry and processed guitar feeding the rack together.
                        remove_link "$guitar_in" "$rack_in"
                    else
                        if [ -n "$noise_out" ]; then
                            remove_link "$noise_out" "$rack_in"
                        fi
                        ensure_link "$guitar_in" "$rack_in"
                    fi
                fi
                ensure_link "$rack_out_l" "$speaker_l"
                ensure_link "$rack_out_r" "$speaker_r"
                ensure_link "$midi_source" "$midi_in"
            }

            ensure_links
            # Ignore unrelated graph changes and coalesce bursts, including the
            # monitor's initial listing and events caused by our own links.
            relevant='guitar-rack-dsp:|Midi-Bridge:SMK25V2: Bluetooth \(capture\)|${denoiserNode}:|alsa_input\.usb-BurrBrown_from_Texas_Instruments_USB_AUDIO_CODEC-00\.|alsa_output\.pci-0000_00_1f\.3\.analog-stereo:'
            pw-link --input --output --links --monitor | while IFS= read -r event; do
                [[ "$event" =~ $relevant ]] || continue
                for ((i = 0; i < 100; i++)); do
                    IFS= read -r -t 0.2 event || break
                done
                ensure_links
            done
        '';
    };
in

{
    home.packages = [ guitarRack denoiser ];

    home.persistence."${persistenceHomePath}".directories = [
        ".config/guitar-rack"
        ".local/state/guitar-rack"
    ];

    home.activation.guitarRackPresets = lib.hm.dag.entryAfter [ "writeBoundary" ] /* sh */ ''
        if [ -d "${guitarixPresetDir}" ] && [ ! -e "${presetDir}/banklist.js" ]; then
            $DRY_RUN_CMD ${pkgsUnstable.coreutils}/bin/mkdir -p "${presetDir}"
            $DRY_RUN_CMD ${pkgsUnstable.coreutils}/bin/cp -a "${guitarixPresetDir}/." "${presetDir}/"
        fi
    '';

    systemd.user.services = {
        guitar-rack-engine = {
            Unit = {
                Description = "Guitar Rack audio engine";
                Requires = [ "pipewire.service" "wireplumber.service" ];
                After = [ "pipewire.service" "wireplumber.service" ];
                PartOf = [ "pipewire.service" ];
            };
            Service = {
                ExecStart = "${guitarRack}/bin/guitar-rack-engine";
                Restart = "always";
                RestartSec = 1;
                KillMode = "mixed";
                TimeoutStopSec = 15;
                Environment = [
                    "RUST_LOG=info"
                    "GUITAR_RACK_PRESET_DIR=${presetDir}/"
                ];
            };
            Install.WantedBy = [ "default.target" ];
        };

        guitar-rack-autolink = {
            Unit = {
                Description = "Auto-link Guitar Rack PipeWire ports";
                Requires = [ "guitar-rack-engine.service" ];
                After = [ "pipewire.service" "wireplumber.service" "guitar-rack-engine.service" ];
                PartOf = [ "pipewire.service" ];
            };
            Service = {
                ExecStart = "${autolink}/bin/guitar-rack-autolink";
                Restart = "always";
                RestartSec = 1;
            };
            Install.WantedBy = [ "default.target" ];
        };

        ${denoiserNode} = {
            Unit = {
                Description = "Noise Repellent input filter for Guitar Rack";
                Requires = [ "pipewire.service" "wireplumber.service" ];
                After = [ "pipewire.service" "wireplumber.service" ];
                PartOf = [ "pipewire.service" ];
            };
            Service = {
                ExecStart = "${denoiser}/bin/${denoiserNode} --headless";
                Restart = "on-failure";
                RestartSec = 1;
            };
            Install.WantedBy = [ "default.target" ];
        };

        guitar-rack-shifter = {
            Unit = {
                Description = "Map SIMSONN shifter positions to Guitar Rack instruments";
                Requires = [ "guitar-rack-engine.service" ];
                After = [ "pipewire.service" "wireplumber.service" "guitar-rack-engine.service" ];
                PartOf = [ "pipewire.service" ];
            };
            Service = {
                ExecStart = "${shifter}/bin/guitar-rack-shifter";
                Restart = "always";
                RestartSec = 1;
            };
            Install.WantedBy = [ "default.target" ];
        };
    };
}
