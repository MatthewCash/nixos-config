#!/usr/bin/env python3
# pyright: reportMissingImports=false

import errno
import json
import os
import socket
import sys
import time

from evdev import InputDevice, ecodes, list_devices


SHIFTER_DEVICE = "/dev/input/simsonn-ac-shifter"
SHIFTER_NAME = "SIMSONN HS PRO AC Shifter"
RECONNECT_SECONDS = 1.0
DISCONNECT_ERRNOS = (errno.ENODEV, errno.EIO, errno.ENOENT, errno.ENXIO)

SHIFTER_BUTTONS = [
    ecodes.BTN_TRIGGER,
    ecodes.BTN_THUMB,
    ecodes.BTN_THUMB2,
    ecodes.BTN_TOP,
    ecodes.BTN_TOP2,
    ecodes.BTN_PINKIE,
    ecodes.BTN_BASE,
    ecodes.BTN_BASE2,
]

GEARS_BY_BUTTON = {
    ecodes.BTN_TRIGGER: (1, "main"),
    ecodes.BTN_THUMB: (2, "Acoustic"),
    ecodes.BTN_THUMB2: (3, "Rock Bass"),
}


def log(message):
    print(f"guitar-rack-shifter: {message}", file=sys.stderr, flush=True)


def find_shifter():
    try:
        dev = InputDevice(SHIFTER_DEVICE)
        if dev.name == SHIFTER_NAME:
            return dev
        dev.close()
    except (FileNotFoundError, PermissionError):
        pass
    except OSError as exc:
        if exc.errno not in DISCONNECT_ERRNOS:
            raise

    for path in list_devices():
        try:
            dev = InputDevice(path)
        except (FileNotFoundError, PermissionError):
            continue
        except OSError as exc:
            if exc.errno in DISCONNECT_ERRNOS:
                continue
            raise

        if dev.name == SHIFTER_NAME:
            return dev
        dev.close()
    return None


def slot_from_buttons(active_buttons):
    for index, code in enumerate(SHIFTER_BUTTONS, start=1):
        if code in active_buttons:
            return index
    return 0


def select_preset(button):
    selection = GEARS_BY_BUTTON.get(button)
    if selection is None:
        return
    gear, preset = selection

    runtime_dir = os.environ.get("GUITAR_RACK_RUNTIME_DIR") or os.environ.get(
        "XDG_RUNTIME_DIR", "/tmp"
    )
    socket_path = os.path.join(runtime_dir, "guitar-rack", "control.sock")
    command = json.dumps(
        {"type": "set_preset", "bank": "my stuff", "preset": preset}
    ).encode() + b"\n"
    expected_preset = f"my stuff/{preset}"

    try:
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
            client.settimeout(2)
            client.connect(socket_path)
            client.sendall(command)
            deadline = time.monotonic() + 2
            with client.makefile() as messages:
                while time.monotonic() < deadline:
                    client.settimeout(max(0.001, deadline - time.monotonic()))
                    line = messages.readline()
                    if not line:
                        break
                    message = json.loads(line)
                    if (
                        message.get("type") == "snapshot"
                        and message["state"]["preset"] == expected_preset
                    ):
                        log(f"gear {gear} -> {preset}")
                        return
    except (OSError, ValueError, KeyError) as exc:
        log(f"could not select {preset}: {exc}")
        return

    log(f"preset selection not confirmed: {preset}")


def follow_shifter(dev):
    active_buttons = set(code for code in dev.active_keys() if code in SHIFTER_BUTTONS)
    current_slot = slot_from_buttons(active_buttons)
    select_preset(SHIFTER_BUTTONS[current_slot - 1] if current_slot else None)

    for event in dev.read_loop():
        if event.type != ecodes.EV_KEY or event.code not in SHIFTER_BUTTONS:
            continue

        if event.value:
            active_buttons.add(event.code)
        else:
            active_buttons.discard(event.code)

        slot = slot_from_buttons(active_buttons)
        if slot == current_slot:
            continue
        current_slot = slot
        select_preset(SHIFTER_BUTTONS[slot - 1] if slot else None)


def main():
    waiting_logged = False

    while True:
        dev = find_shifter()
        if dev is None:
            if not waiting_logged:
                log("waiting for SIMSONN HS PRO AC Shifter")
                waiting_logged = True
            time.sleep(RECONNECT_SECONDS)
            continue

        waiting_logged = False
        try:
            log(f"watching {dev.path}")
            follow_shifter(dev)
        except PermissionError as exc:
            log(f"permission denied: {exc}")
            time.sleep(RECONNECT_SECONDS)
        except OSError as exc:
            if exc.errno not in DISCONNECT_ERRNOS:
                raise
            log("shifter disconnected")
            time.sleep(RECONNECT_SECONDS)
        finally:
            dev.close()


if __name__ == "__main__":
    raise SystemExit(main())
