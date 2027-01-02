#!/usr/bin/python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Offline tests. Never open a real HDMI device or change system settings."""
import importlib.util
from pathlib import Path
import unittest
from unittest.mock import patch


def load(name):
    spec = importlib.util.spec_from_file_location(name, Path(__file__).with_name(name + ".py"))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


s = load("session")


class Policy(unittest.TestCase):
    def setUp(self):
        self.now = 0
        self.record = None
        self.address = "ay 0"
        self.target = "y 5"
        self.session = s.Session()
        for name in ["log", "CLOCK", "run", "dbus", "ready", "prop", "route", "gain",
                     "setting", "capabilities", "local_volume", "stale_lookup", "attached"]:
            patcher = patch.object(s, name)
            patcher.start()
            self.addCleanup(patcher.stop)
        s.CLOCK.side_effect = lambda: self.now
        s.prop.side_effect = lambda k: self.address if k == "LogicalAddresses" else self.target
        s.ready.return_value = True
        s.run.return_value = "active"
        s.dbus.return_value = ""
        s.local_volume.return_value = None
        s.capabilities.return_value = True
        s.attached.return_value = True
        s.setting.return_value = "Value: true (Saved: true)"
        s.gain.return_value = "Volume: 1.00"
        s.route.return_value = "external"

    def event(self, state, now, count=0):
        self.now = now
        self.record = count, state
        self.session.transition(self.record, now)

    def fire(self, action=None):
        if action:
            self.assertEqual(self.session.action, action)
        self.assertIsNotNone(self.session.due)
        self.now = self.session.due
        self.session.execute(lambda: self.record)

    def test_healthy_discovery_does_not_duplicate_traffic(self):
        self.event(s.IDLE, 0)
        self.address = "ay 1 4"
        self.event(s.ACK, 15)
        self.event(s.AUDIO, 17)
        self.fire("audio")
        self.assertIsNone(self.session.due)
        s.dbus.assert_not_called()
        s.run.assert_not_called()
        s.local_volume.assert_not_called()

    def test_old_fault_does_not_race_startup(self):
        self.event(s.FAULT, 0, 4)
        self.assertGreaterEqual(self.session.due, 22)
        self.address = "ay 1 8"
        self.event(s.ACK, 14, 4)
        self.event(s.AUDIO, 16, 4)
        self.fire("audio")
        s.local_volume.assert_not_called()
        s.dbus.assert_not_called()

    def test_fault_two_attempts_with_real_backoff(self):
        self.event(s.IDLE, 0)
        self.event(s.FAULT, 10, 1)
        self.fire("local")
        self.assertGreaterEqual(self.session.due, 25)
        self.fire("retry")
        self.assertIn("Reload", s.dbus.call_args.args)
        self.event(s.FAULT, 30, 2)
        self.fire("local")
        self.assertGreaterEqual(self.session.due, 95)
        self.fire("retry")
        self.event(s.FAULT, 105, 3)
        self.fire("local")
        self.assertIsNone(self.session.due)
        self.assertEqual(s.dbus.call_count, 2)
        self.event(s.HEARD, 200, 3)
        self.fire("retry")
        self.event(s.FAULT, 210, 4)
        self.fire("local")
        self.event(s.HEARD, 220, 4)
        self.assertEqual(s.dbus.call_count, 3)
        self.assertIsNone(self.session.due)

    def test_silent_driver_cannot_cause_unbounded_polling(self):
        self.event(s.IDLE, 0)
        for step in ("initial", "retry", "verify", "retry", "verify"):
            self.fire(step)
        self.assertEqual(s.dbus.call_count, 2)
        self.assertIsNone(self.session.due)

    def test_existing_address_is_preserved(self):
        self.address = "ay 1 11"
        self.event(s.AUDIO, 0)
        self.event(s.FAULT, 300, 1)
        self.fire("local")
        self.fire("retry")
        self.assertEqual(s.dbus.call_args.args[4:], ("SendReceiveRawMessage",
                         "ayyyq", "1", "143", "0", "144", "1500"))
        self.event(s.ACK, 320, 1)
        self.fire("check")
        self.assertEqual(s.dbus.call_args.args[4:], ("GetAudioStatus", "y", "5"))
        self.event(s.AUDIO, 330, 1)
        self.fire("audio")
        self.assertEqual(self.session.attempts, 0)

    def test_no_display_no_reload(self):
        self.event(s.FAULT, 1, 3)
        self.fire("initial")
        s.ready.return_value = False
        self.fire("retry")
        s.dbus.assert_not_called()

    def test_empty_dbus_result_does_not_mean_empty_address(self):
        self.address = None
        self.event(s.IDLE, 0)
        self.fire("initial")
        self.fire("retry")
        s.dbus.assert_not_called()

    def test_loss_of_route_during_recovery(self):
        self.event(s.IDLE, 0)
        self.fire("initial")
        self.record = (1, s.FAULT)
        self.fire("retry")
        s.dbus.assert_not_called()

    def test_do_not_unmute_or_replace_user_volume(self):
        self.address = "ay 1 4"
        self.session.local_gain = "Volume: 1.00"
        s.setting.return_value = "Value: false (Saved: true)"
        s.route.return_value = "local"
        s.gain.return_value = "Volume: 0.70 [MUTED]"
        self.event(s.AUDIO, 0)
        self.fire("audio")
        s.run.assert_not_called()
        self.assertIsNone(self.session.local_gain)

    def test_do_not_claim_a_user_disabled_preference(self):
        self.address = "ay 1 4"
        s.setting.return_value = "Value: false (Saved: true)"
        s.route.return_value = "local"
        self.event(s.AUDIO, 0)
        self.fire("audio")
        s.run.assert_not_called()
        s.local_volume.assert_not_called()

    def test_restores_own_runtime_fallback_only(self):
        self.address = "ay 1 4"
        self.session.local_gain = "Volume: 1.00"
        s.setting.return_value = "Value: false (Saved: true)"
        s.route.return_value = "local"
        self.event(s.AUDIO, 0)
        self.fire("audio")
        s.run.assert_called_once_with("wpctl", "settings", s.SETTING, "true")
        self.assertIsNone(self.session.local_gain)

    def test_stale_pipewire_once_while_idle(self):
        self.address = "ay 1 4"
        s.stale_lookup.return_value = True
        s.attached.return_value = False
        s.route.side_effect = [None, "external", "local"]
        s.setting.side_effect = ["Value: true (Saved: true)", "Value: true (Saved: true)",
                                 "Value: false (Saved: true)"]
        s.local_volume.return_value = "Volume: 1.00"
        self.event(s.AUDIO, 0)
        self.fire("audio")
        s.run.assert_not_called()
        self.fire("audio")
        s.run.assert_called_once_with("wpctl", "settings", s.SETTING, "true")
        self.assertIsNone(self.session.due)

    def test_busy_never_resets_the_audio_device(self):
        self.address = "ay 1 4"
        s.stale_lookup.return_value = True
        s.attached.return_value = False
        s.route.return_value = None
        self.event(s.AUDIO, 0)
        for _ in range(6):
            self.fire("audio")
        self.assertIsNone(self.session.due)
        s.local_volume.assert_not_called()
        s.dbus.assert_not_called()

    def test_single_audio_restart_if_unavailable(self):
        self.address = "ay 1 4"
        s.capabilities.return_value = False
        self.event(s.AUDIO, 0)
        for _ in range(6):
            self.fire("audio")
        self.assertEqual(len([c for c in s.run.call_args_list if "try-restart" in c.args]), 1)
        self.assertIsNone(self.session.due)

    def test_disabled_volume_provider_stays_disabled(self):
        self.address = "ay 1 4"
        s.capabilities.return_value = False
        s.run.return_value = "inactive"
        self.event(s.AUDIO, 0)
        self.fire("audio")
        self.assertFalse(any("try-restart" in c.args for c in s.run.call_args_list))


if __name__ == "__main__":
    unittest.main(verbosity=2)
