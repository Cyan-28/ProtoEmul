"""A computer on the network made of the chip alone: it answers ARP and ping with no host software.

Channel 0 receives (programs/ping_receive.asm), channel 1 sends (programs/ping_send.asm), and the channel
link joins them. After start() the host is not needed. It can watch, and swap either program.
"""
import re
from pathlib import Path

import line_config

CLOCK_HZ, PERIOD = 60_000_000, 60
PROGRAMS = Path(__file__).resolve().parents[2] / 'programs'


def programs(mac, ip):
    """The text of both programs with the addresses filled in: receiver, sender."""
    mac, ip = bytes(mac), bytes(ip)
    if len(mac) != 6 or len(ip) != 4:
        raise ValueError('need a 6-byte MAC and a 4-byte IPv4 address')
    values = {f'MAC{n}': mac[n] for n in range(6)} | {f'IP{n}': ip[n] for n in range(4)}
    return [re.sub(r'\b(MAC[0-5]|IP[0-3])\b', lambda found: str(values[found[0]]),
                   re.sub(';.*', '', (PROGRAMS / name).read_text(encoding='utf-8')))
            for name in ('ping_receive.asm', 'ping_send.asm')]


def setup(client, mac, ip):
    """Line engines, addresses and the link. The channels must be released; load the programs after this."""
    mac, ip = bytes(mac), bytes(ip)
    words = line_config.ethernet_10base_t(CLOCK_HZ)
    client.line_setup(words, 1)
    client.line_setup(words, 0, counted=True, link=True)
    client.line_word(8, int.from_bytes(mac[4:], 'big'), 0)
    client.line_word(9, int.from_bytes(ip[2:], 'big'), 0)
