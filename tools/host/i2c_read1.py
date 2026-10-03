"""Development FIFO format for the 30-word single-byte I2C read program.

Decoding a response does not establish STOP completion. This has no transport
or device access; the eventual SPI host driver supplies the FIFO bytes/status.
"""


def request_byte(address):
    if type(address) is not int or not 0x08 <= address <= 0x77:
        raise ValueError('ordinary seven-bit address must be 0x08..0x77')
    return (address << 1) | 1


def decode_response(address, response):
    """Return the data byte on ACK, or None on address NACK; reject bad framing."""
    request = request_byte(address)
    values = list(response)
    if not values or any(type(v) is not int or not 0 <= v <= 255 for v in values):
        raise ValueError('response must contain byte values')
    if (values[0] & 0xFE) != ((request << 1) & 0xFE):
        raise ValueError('address echo mismatch')
    nack = values[0] & 1
    if len(values) != (1 if nack else 2):
        raise ValueError('NACK requires one response byte; ACK requires two')
    return None if nack else values[1]
