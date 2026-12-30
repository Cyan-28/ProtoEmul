"""Draw the protocols of docs/flexibility-trial.md: draw_protocols.py RANDOMNESS_HEX"""
import hashlib
import sys

randomness = sys.argv[1].strip().lower()
order = sorted(range(20), key=lambda n: hashlib.sha256(f"{randomness}:{n}".encode()).hexdigest())
print("Drawn:", *order[:4])
