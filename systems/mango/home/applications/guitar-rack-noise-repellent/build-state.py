import json
import struct
import sys
import xml.etree.ElementTree as ET


def encode(data):
    alphabet = ".ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+"
    bits = int.from_bytes(data, "little")
    return f"{len(data)}." + "".join(
        alphabet[(bits >> i) & 63] for i in range(0, len(data) * 8, 6)
    )


settings = json.load(sys.stdin)
root = ET.Element("PARAMETERS")
for key, value in settings["parameters"].items():
    ET.SubElement(root, "PARAM", id=key, value=str(float(value)))

profiles = ET.SubElement(root, "LEARNED_PROFILES")
for profile in settings["profiles"]:
    bins = profile["bins"]
    ET.SubElement(
        profiles, "CHANNEL_PROFILE",
        channel=str(profile["channel"]),
        mode=str(profile["mode"]),
        blockCount=str(profile["blockCount"]),
        size=str(len(bins)),
        data=encode(struct.pack(f"<{len(bins)}f", *bins)),
    )

curve = ET.SubElement(root, "REDUCTION_CURVE")
for node in settings["reductionCurve"]:
    ET.SubElement(curve, "NODE", x=str(node["x"]), y=str(node["y"]))

xml = ET.tostring(root, encoding="utf-8", xml_declaration=True)
state = encode(struct.pack("<4sI", b"VC2!", len(xml)) + xml + b"\0")
plugin = "https://github.com/lucianodato/noise-repellent#v0"
print(f"""@prefix lv2: <http://lv2plug.in/ns/lv2core#> .
@prefix pset: <http://lv2plug.in/ns/ext/presets#> .
@prefix state: <http://lv2plug.in/ns/ext/state#> .

<> a pset:Preset ;
    lv2:appliesTo <{plugin}> ;
    lv2:port [ lv2:symbol "enabled" ; pset:value 1.0 ],
             [ lv2:symbol "freeWheeling" ; pset:value 0.0 ] ;
    state:state [ <{plugin}:StateString> "{state}" ] .""")
