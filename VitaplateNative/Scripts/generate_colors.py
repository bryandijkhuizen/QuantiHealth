#!/usr/bin/env python3
"""Writes one color set per token in Design/merk/tokens.json into Assets.xcassets."""
import json, os, re, sys

root = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
tokens = json.load(open(os.path.join(root, "Design/merk/tokens.json")))["color"]
assets = os.path.join(root, "VitaplateNative/Resources/Assets.xcassets")


def components(value):
    value = value.strip()
    if value.startswith("#"):
        r, g, b = (int(value[i:i + 2], 16) for i in (1, 3, 5))
        return r, g, b, 1.0
    m = re.match(r"rgba\((\d+),\s*(\d+),\s*(\d+),\s*([\d.]+)\)", value)
    if not m:
        sys.exit(f"Unsupported color value: {value}")
    return int(m[1]), int(m[2]), int(m[3]), float(m[4])


def entry(value, dark):
    r, g, b, a = components(value)
    item = {
        "idiom": "universal",
        "color": {
            "color-space": "srgb",
            "components": {
                "red": f"0x{r:02X}", "green": f"0x{g:02X}", "blue": f"0x{b:02X}", "alpha": f"{a:.3f}",
            },
        },
    }
    if dark:
        item["appearances"] = [{"appearance": "luminosity", "value": "dark"}]
    return item


for name, token in tokens.items():
    set_name = "".join(part.capitalize() for part in name.split("-"))
    folder = os.path.join(assets, "Colors", f"{set_name}.colorset")
    os.makedirs(folder, exist_ok=True)
    contents = {
        "info": {"author": "xcode", "version": 1},
        "colors": [entry(token["light"], False), entry(token["dark"], True)],
    }
    with open(os.path.join(folder, "Contents.json"), "w") as f:
        json.dump(contents, f, indent=2)
        f.write("\n")
    print(set_name)
