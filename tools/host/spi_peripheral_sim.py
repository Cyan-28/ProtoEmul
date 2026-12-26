"""External SPI-controller pins for the interactive RTL bridge; no host shortcuts."""
from spi_sim import SimSpi


class PeripheralSim(SimSpi):
    def drive(self, value):
        # Channel 0: externally drive MOSI, SCLK and CS, never MISO.
        self._request(f'D {value:02x} 0b', 'DRIVE')

    def pins(self):
        fields = self._request('P', 'PINS ').split()
        if len(fields) != 4:
            raise RuntimeError('malformed pad observation')
        return tuple(int(value, 16) for value in fields[1:])

    def select(self):
        self.drive(0)
        self.advance(32)

    def bit(self, mosi, expected):
        self.drive(int(mosi))
        self.advance(32)
        pads, _, enables = self.pins()
        assert enables & 4 and bool(pads & 4) == bool(expected), 'device reply mismatch'
        assert not enables & 0xb, 'device drives controller-owned pins'
        self.drive(2 | int(mosi))
        self.advance(32)
        high_pads, _, high_enables = self.pins()
        assert high_enables & 4 and (high_pads & 4) == (pads & 4), 'MISO changed during SCLK high'

    def deselect(self):
        self.drive(8)
        self.advance(16)
        assert not self.pins()[2] & 4, 'MISO did not release after CS'
        self.advance(32)

    def transfer(self, value, reply):
        self.select()
        for bit in range(7, -1, -1):
            self.bit((value >> bit) & 1, (reply >> bit) & 1)
        self.deselect()
