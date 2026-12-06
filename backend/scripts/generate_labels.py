"""Generate printable sample QR labels that decode offline."""
from pathlib import Path
import qrcode

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "assets" / "labels"
OUT.mkdir(parents=True, exist_ok=True)

LABELS = {
    "toffee_pack.png": "4791000123457",
    "vanilla_tub.png": "CS-VANILLA-TUB",
    "chocolate_tub.png": "CS-CHOCO-TUB",
    "fishbun_tray.png": "CS-FISHBUN-TRAY",
}

def main():
    for name, payload in LABELS.items():
        img = qrcode.make(payload)
        path = OUT / name
        img.save(path)
        print(f"Wrote {path} -> {payload}")

if __name__ == "__main__":
    main()
