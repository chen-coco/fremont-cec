#!/usr/bin/python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Fremont CEC session support. Use driver notifications and bounded recovery attempts."""
import json
import os
from pathlib import Path
import select
import subprocess
import time

ROOT = Path("/sys/bus/cec/devices/cec0")
ENGINE = Path("/sys/module/cros_ec_cec/version")
HDMI = Path("/sys/class/drm/card0-HDMI-A-1")
DRIVER = "1.1.0-fremont-pa3"
IDLE, FAULT, HEARD, ACK, AUDIO = range(5)
BUS = "com.steampowered.CecDaemon1"
BASE = "/com/steampowered/CecDaemon1"
OBJ = BASE + "/Devices/Cec0"
API = BUS + ".CecDevice1"
SETTING = "monitor.alsa.enable-external-volume-control"
CARD = "alsa_card.pci-0000_03_00.1"
SINK = "alsa_output.pci-0000_03_00.1.hdmi-stereo"
AUDIO_UNIT = "cec-audio-control.service"
PLAYBACK = {"ay 1 4", "ay 1 8", "ay 1 11"}
CLOCK = time.monotonic


def log(*items):
    print(*items, flush=True)


def run(*args, timeout=5):
    try:
        p = subprocess.run(args, timeout=timeout, text=True,
                           stderr=subprocess.DEVNULL, stdout=subprocess.PIPE,
                           env=dict(os.environ, LC_ALL="C", PATH="/usr/bin:/bin"))
    except (OSError, subprocess.TimeoutExpired):
        return None
    return p.stdout.strip() if p.returncode == 0 else None


def dbus(*args):
    return run("busctl", "--user", "--auto-start=no", "--timeout=8s",
               *args, timeout=10)


def prop(name):
    return dbus("get-property", BUS, OBJ, API, name)


def ready():
    try:
        if ENGINE.read_text().strip() != DRIVER or (HDMI / "status").read_text().strip() != "connected":
            return False
        if ((HDMI / "enabled").read_text().strip() != "enabled"
                or (HDMI / "dpms").read_text().strip() != "On"):
            return False
    except OSError:
        return False
    pa = prop("PhysicalAddress")
    return bool(pa and pa.startswith("q ") and pa not in ("q 65535", "q 0"))


def setting():
    return run("wpctl", "settings", SETTING)


def route():
    """Changing this setting recreates all ALSA nodes. Only use an idle,
    single-card Fremont with the original HDMI PCM sink and no active audio."""
    try:
        data = json.loads(run("pw-dump") or "[]")
        infos = [x["info"] for x in data if x["type"] == "PipeWire:Interface:Node"]
        cards = [x["info"]["props"] for x in data if x["type"] == "PipeWire:Interface:Device"
                 and x["info"]["props"].get("device.api") == "alsa"]
        if len(cards) != 1 or cards[0].get("device.name") != CARD:
            return None
        sinks = [n["props"].get("node.name") for n in infos
                 if n["props"].get("media.class") == "Audio/Sink"]
        if sinks != [SINK] or any(n.get("state") == "running"
                                  and "Audio" in n["props"].get("media.class", "") for n in infos):
            return None
        ext = cards[0].get("api.alsa.external-volume-control")
        if ext and ext != f"unix:/run/user/{os.getuid()}/cec-audio-control/org.pipewire.ExternalVolume":
            return None
        return "external" if ext else "local"
    except (ValueError, KeyError, TypeError, AttributeError):
        return None


def gain():
    return run("wpctl", "get-volume", "@DEFAULT_AUDIO_SINK@")


def local_volume():
    if (setting() != "Value: true (Saved: true)" or route() != "external"
            or gain() != "Volume: 1.00"):
        return None
    if run("wpctl", "settings", SETTING, "false") is None:
        return None
    log("Selected runtime software volume without changing the saved preference.")
    for _ in range(8):
        time.sleep(0.25)
        if route() == "local":
            return gain()
    return None


def capabilities():
    """Read the running service's cache. Do not activate a disabled service."""
    if run("systemctl", "--user", "is-active", AUDIO_UNIT) != "active":
        return False
    endpoint = "/run/user/%d/cec-audio-control/org.pipewire.ExternalVolume" % os.getuid()
    raw = run("varlinkctl", "call", endpoint, "org.pipewire.ExternalVolume.GetCapabilities",
              '{"device":""}', timeout=3)
    try:
        data = json.loads(raw or "{}")
        return (data.get("writeVolumeRelative") is True and data.get("writeMuteToggle") is True
                and "hdmi-output-0" in data.get("routes", []))
    except (ValueError, TypeError, AttributeError):
        return False


def attached():
    """Profile on the validated SteamOS build when relative volume and mute are active."""
    try:
        for obj in json.loads(run("pw-dump") or "[]"):
            if obj.get("type") != "PipeWire:Interface:Device":
                continue
            info = obj["info"]
            if info["props"].get("device.name") != CARD:
                continue
            for item in info["params"]["Route"]:
                if item.get("name") == "hdmi-output-0":
                    flags = item.get("props", {}).get("volumeControlFlags")
                    return flags in ("id-00000024", 36)
    except (ValueError, TypeError, KeyError, AttributeError):
        pass
    return None


def stale_lookup():
    invocation = run("systemctl", "--user", "show", "wireplumber.service",
                     "--property=InvocationID", "--value")
    if not invocation:
        return False
    entry = run("journalctl", "--user", "-b", "--no-pager", "-o", "cat",
                "-g", "ExternalVolume.OperationUnsupported", "-n", "1",
                "_SYSTEMD_INVOCATION_ID=" + invocation)
    return bool(entry and "ExternalVolume.OperationUnsupported" in entry)


def playback():
    return prop("LogicalAddresses") in PLAYBACK


def route5():
    return playback() and prop("AudioLogicalAddress") == "y 5"


def reload_cecd():
    return dbus("call", BUS, BASE + "/Daemon", BUS + ".Config1", "Reload")


def check_tv():
    return dbus("call", BUS, OBJ, API, "SendReceiveRawMessage",
                "ayyyq", "1", "143", "0", "144", "1500")


def check_mode():
    # The async answer must go through cecd's normal SystemAudioModeStatus handler.
    return dbus("call", BUS, OBJ, API, "SendRawMessage", "ayy", "1", "125", "5")


class Session:
    """After two unsuccessful attempts only a real peer can grant one extra attempt."""
    def __init__(self):
        self.last_state = None
        self.action = self.due = None
        self.local_gain = None
        self.attempts = 0
        self.last_attempt = -1000.0
        self.troubled = False
        self.peer_attempt = False
        self.mode_checked = self.audio_checked = self.audio_restarted = False
        self.refreshed = False
        self.defers = 0

    def schedule(self, action, due):
        self.action, self.due = action, due

    def transition(self, record, now):
        if self.last_state == record:
            return
        first = self.last_state is None
        self.last_state = record
        count, state = record
        log("Fremont CEC transport events", count, "state", state)
        self.action = self.due = None
        if state in (FAULT, HEARD):
            self.troubled = True
            self.refreshed = self.mode_checked = self.audio_checked = False
            self.audio_restarted = False
            self.defers = 0
            if first:
                # pa3 preserves an earlier fault during a service restart.
                self.schedule("initial", now + 24)
            elif state == FAULT:
                self.schedule("local", now + 3)
            elif not self.peer_attempt:
                self.schedule("retry", max(now + 4, self.last_attempt + 14))
        elif state == AUDIO:
            self.schedule("audio", now + 2)
        elif state == ACK:
            self.schedule("check", now + 9)
        elif state == IDLE:
            self.refreshed = self.audio_restarted = self.audio_checked = self.mode_checked = False
            self.defers = 0
            self.schedule("initial", now + 26)

    def plan(self, now):
        if self.attempts < 2:
            # Count from the latest fault as well as from the last attempt.
            delay = 13 if self.attempts == 0 else 68
            self.schedule("retry", max(now + delay, self.last_attempt + delay))

    def audio_later(self):
        # Only read local state while a stream is active. Never interrupt it.
        if self.defers < 5:
            self.defers += 1
            self.schedule("audio", CLOCK() + (3, 7, 20, 45, 120)[self.defers - 1])

    def restore(self, read):
        if not route5() or read() != self.last_state:
            return
        if not capabilities():
            if not self.audio_restarted and run("systemctl", "--user", "is-active", AUDIO_UNIT) == "active":
                self.audio_restarted = True
                if read() == self.last_state:
                    run("systemctl", "--user", "--no-block", "try-restart", AUDIO_UNIT)
                    log("Refreshing an unavailable audio provider once after a real reply.")
            self.audio_later()
            return
        self.attempts = 0
        self.troubled = self.peer_attempt = False
        if self.local_gain is None:
            if self.refreshed or setting() != "Value: true (Saved: true)":
                return
            if attached() is True:
                self.refreshed = True
                log("PipeWire external volume is already attached.")
                return
            if not stale_lookup():
                return
            if route() != "external":
                self.audio_later()
                return
            if gain() != "Volume: 1.00" or read() != self.last_state:
                return
            self.refreshed = True
            self.local_gain = local_volume()
        if self.local_gain is None or self.local_gain != "Volume: 1.00":
            return
        if setting() != "Value: false (Saved: true)" or gain() != self.local_gain:
            log("Keeping the current audio setting or user-adjusted gain.")
            self.local_gain = None
            return
        if route() != "local":
            self.audio_later()
            return
        if (ready() and route5() and read() == self.last_state
                and run("wpctl", "settings", SETTING, "true") is not None):
            self.local_gain = None
            self.refreshed = True
            log("Audio system 5 replied. Restored runtime external volume.")

    def execute(self, read):
        action, self.action, self.due = self.action, None, None
        if read() != self.last_state or not ready() or read() != self.last_state:
            return
        state = self.last_state[1]
        if action == "initial":
            if state == IDLE and playback():
                return
            self.troubled = True
            action = "local"
        if action == "local":
            if self.local_gain is None and read() == self.last_state:
                self.local_gain = local_volume()
            self.plan(CLOCK())
        elif action == "retry":
            if self.attempts >= 2:
                if state != HEARD or self.peer_attempt:
                    return
                self.peer_attempt = True
            current = prop("LogicalAddresses")
            if current not in PLAYBACK and current != "ay 0":
                return
            if read() != self.last_state:
                return
            self.attempts += 1
            self.last_attempt = CLOCK()
            if current == "ay 0":
                log("No address. Requesting one deferred registration", self.attempts)
                reload_cecd()
            else:
                log("Keeping the registered address. Checking TV power status", self.attempts)
                check_tv()
            # The driver event normally replaces this timer. Cover a silent failure.
            self.schedule("verify", CLOCK() + 11)
        elif action == "verify":
            if state in (FAULT, HEARD) or not playback():
                self.plan(CLOCK())
        elif action == "check" and playback():
            if prop("AudioLogicalAddress") == "y 5":
                if self.audio_checked or read() != self.last_state:
                    return
                self.audio_checked = True
                if not capabilities() and run("systemctl", "--user", "is-active", AUDIO_UNIT) == "active":
                    self.audio_restarted = True
                    if read() == self.last_state:
                        run("systemctl", "--user", "--no-block", "try-restart", AUDIO_UNIT)
                elif self.troubled and read() == self.last_state:
                    dbus("call", BUS, OBJ, API, "GetAudioStatus", "y", "5")
            elif self.troubled and not self.mode_checked and read() == self.last_state:
                self.mode_checked = True
                check_mode()
                self.schedule("check", CLOCK() + 7)
        elif action == "audio":
            self.restore(read)


def main():
    if ENGINE.read_text().strip() != DRIVER or Path("/dev/cec1").exists():
        return
    path = ROOT.resolve(strict=True).parent / "fremont_link"
    with path.open("rb", buffering=0) as link:
        def read():
            link.seek(0)
            count, state = map(int, link.read(128).split())
            if state not in range(5) or count < 0:
                raise ValueError("bad CEC state")
            return count, state
        poller = select.poll()
        poller.register(link, select.POLLPRI | select.POLLERR)
        session = Session()
        while True:
            session.transition(read(), CLOCK())
            if session.due is None:
                poller.poll()
            elif session.due > CLOCK():
                poller.poll(max(1, int((session.due - CLOCK()) * 1000)))
            else:
                session.execute(read)


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError) as exc:
        log("CEC link unavailable. Session support exiting.", exc)
