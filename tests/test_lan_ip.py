"""With WireGuard on, wg0 is listed before wlan0: every reader must give the LAN address (owner, 2026-12-30)."""
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
WG = """wg0       Link encap:UNSPEC  HWaddr 00-00
          inet addr:10.99.0.2  P-t-P:10.99.0.2  Mask:255.255.255.0
          UP POINTOPOINT RUNNING NOARP  MTU:1380  Metric:1

"""
LAN = """lo        Link encap:Local Loopback
          inet addr:127.0.0.1  Mask:255.0.0.0

wlan0     Link encap:Ethernet  HWaddr 02:00:00:00:00:01
          inet addr:192.168.77.24  Bcast:192.168.77.255  Mask:255.255.255.0

"""
IPA = """1: lo: <LOOPBACK,UP> mtu 65536
    inet 127.0.0.1/8 scope host lo
4: wg0: <POINTOPOINT,NOARP,UP> mtu 1380
    inet 10.99.0.2/24 scope global wg0
3: wlan0: <BROADCAST,UP> mtu 1500
    inet 192.168.77.24/24 brd 192.168.77.255 scope global wlan0
"""


def text(f):
    return (ROOT / f).read_text(encoding='utf-8')


class LanIp(unittest.TestCase):
    def run_(self, code, ifconfig):
        d = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, d, True)
        (d / 'if.txt').write_text(ifconfig)
        r = subprocess.run(['sh', '-c', 'ifconfig() { cat %s/if.txt; }\n%s' % (d, code)], capture_output=True, text=True, timeout=10)
        self.assertEqual(r.stderr, '')
        return r.stdout.strip()

    def readers(self):
        def fn(f, name):
            s = text(f)
            i = re.search(r'^%s\(\)' % name, s, re.M).start()
            return s[i:s.index('\n}\n', i) + 3].replace('/tmp/camera_ip.txt', '/none')

        def part(f, start, end):
            s = text(f)
            i = s.index(start)
            return s[i:s.index(end, i)]
        yield 'mqtt-bridge', fn('scripts/mqtt-bridge.sh', 'detect_primary_ip_current') + 'detect_primary_ip_current'
        yield 'state.cgi', fn('www/cgi-bin/state.cgi', 'detect_primary_ip') + 'detect_primary_ip; echo "$primary_ip"'
        yield 'telemetry', part('scripts/mqtt.d/telemetry.sh', '    slow_primary_ip="$(ifconfig', '\n  fi\n') + '\necho "$slow_primary_ip"'
        yield 'network.cgi', 'interfaces_text="$(ifconfig)"\n' + part('www/cgi-bin/network.cgi', 'primary_ip="$(printf', '\n') + '\necho "$primary_ip"'
        yield 'https-server', part('controlscripts/https-server', '    _ip="$(ifconfig', '\n') + '\necho "$_ip"'

    def test_lan_address_with_and_without_the_tunnel(self):
        names = []
        for name, code in self.readers():
            for txt in (WG + LAN, LAN + WG, LAN):
                self.assertEqual(self.run_(code, txt), '192.168.77.24', name)
            self.assertNotIn('10.99', self.run_(code, WG), name)       # no Wi-Fi address yet: never the tunnel
            if name == 'network.cgi':                                  # falls back on "ip addr"
                self.assertEqual(self.run_(code, IPA), '192.168.77.24')
            names.append(name)
        self.assertEqual(len(names), 5)


if __name__ == '__main__':
    unittest.main()
