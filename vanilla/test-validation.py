#!/usr/bin/env python3
"""Host-side unit tests; the real APK solver runs during rootfs preparation."""
import importlib.util
from pathlib import Path
import unittest

def module(name, filename):
    spec = importlib.util.spec_from_file_location(name, Path(__file__).with_name(filename))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod

p = module("protection", "protect-packages.py")
k = module("parity", "check-kernel-config.py")

class Tests(unittest.TestCase):
    def test_selective_pins(self):
        packages = p.parse_manifest("luci-base 26.288.56989~75a306d\n"
            "ucode - 2026.01.16~85922056-r2\n"
            "libubox20260213 2026.11.02~ff13b89e-r1\n"
            "kmod-mt76-core 6.12.112.2026.03.19~39c960c3-r7\n"
            "netifd 2026.02.26~cbb83a18-r3\n"
            "https-dns-proxy 2026.10.19-r1\n")
        pins = p.pins_for(packages)
        self.assertEqual(set(pins), {"libubox20260213", "kmod-mt76-core", "netifd", "https-dns-proxy"})
        world = p.update_world("luci-base\nucode\nnetifd\nother>=1\n", pins)
        self.assertIn("netifd=2026.02.26~cbb83a18-r3\n", world)
        self.assertIn("luci-base\n", world)
        self.assertIn("ucode\n", world)
        self.assertIn("other>=1\n", world)
        self.assertNotIn("\nnetifd\n", world)
        self.assertEqual(world, p.update_world(world, pins))

    def test_conflict(self):
        with self.assertRaises(ValueError):
            p.update_world("!netifd\n", {"netifd": "1"})

    def test_duplicate(self):
        with self.assertRaises(ValueError):
            p.parse_manifest("netifd 1\nnetifd 2\n")

    def test_kernel_allowlist(self):
        rows = k.compare({"CONFIG_GCC_VERSION": "140300", "CONFIG_NF_FLOW_TABLE": "m"},
                         {"CONFIG_GCC_VERSION": "150300", "CONFIG_NF_FLOW_TABLE": "y"})
        self.assertEqual([r[0] for r in rows if not r[3]], ["CONFIG_NF_FLOW_TABLE"])

    def test_rust_probes_only_when_disabled(self):
        for name in k.RUST_PROBES:
            self.assertTrue(k.compare({name: "0"}, {name: "1"})[0][3])
            self.assertFalse(k.compare({"CONFIG_RUST": "y", name: "0"},
                                       {"CONFIG_RUST": "y", name: "1"})[0][3])
        self.assertFalse(k.compare({}, {"CONFIG_RUSTC_UNREVIEWED": "y"})[0][3])
        self.assertFalse(k.compare({}, {"CONFIG_RUST": "y"})[0][3])

if __name__ == "__main__":
    unittest.main()
