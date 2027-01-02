#!/usr/bin/env python3
"""Build compact offline territory asset from pinned Natural Earth GeoJSON.
Input files must be v5.1.1 unmodified; no network at runtime or during CI."""
import hashlib
import json
import pathlib
import sys

EXPECTED = [
    "3e458fc036ad0a66411f2c1e6cac49c5d7bfb81cb1123bc513b22511a2b7fdeb",
    "69a0e06e640b2d505858ae1cb63034e4677f3000b35a98e16312932b98c426b9",
]
FIELDS_COUNTRY = ("ADM0_A3", "ADMIN", "NAME", "NAME_LONG", "NAME_PT",
                  "NAME_EN", "NAME_ES", "FORMAL_EN", "ISO_A2", "ISO_A3")
FIELDS_REGION = ("name", "name_en", "name_pt", "name_es", "iso_3166_2", "postal")
ADDITIONAL = {
    "USA": ["EUA", "Estados Unidos da América", "United States", "USA"],
    "GBR": ["UK", "Reino Unido", "United Kingdom"],
    "CZE": ["República Tcheca", "Tchéquia", "Czech Republic"],
    "CIV": ["Costa do Marfim", "Côte d’Ivoire", "Ivory Coast"],
    "CPV": ["Cabo Verde", "Cape Verde"],
    "COD": ["Congo", "Congo-Kinshasa", "RDC"],
    "COG": ["Congo", "Congo-Brazzaville"],
    "KOR": ["Coreia", "Korea", "Coréia do Sul"],
    "PRK": ["Coreia", "Korea", "Coréia do Norte"],
}
def read(path, checksum):
    raw = pathlib.Path(path).read_bytes()
    if hashlib.sha256(raw).hexdigest() != checksum:
        raise ValueError("Unexpected data checksum")
    return json.loads(raw)["features"]

def geometry(g):
    polygons = [g["coordinates"]] if g["type"] == "Polygon" else g["coordinates"]
    result = []
    for polygon in polygons:
        rings = []
        for ring in polygon:
            pts = []
            for lon, lat, *_ in ring:
                p = (round(lon * 1000), round(lat * 1000))
                if not pts or pts[-1] != p:
                    pts.append(p)
            if len(set(pts)) >= 3:
                if pts[-1] != pts[0]:
                    pts.append(pts[0])
                rings.append([coord for p in pts for coord in p])
            elif not rings:
                # Never promote a remaining interior ring to an exterior ring.
                break
        if rings:
            result.append(rings)
    return result

def aliases(p, fields, more=()):
    return sorted(set(v.strip() for v in [*(p.get(k) for k in fields), *more]
                      if isinstance(v, str) and v.strip() and v.strip() != "-99"))

def record(feature, region=False):
    p = feature["properties"]
    if region:
        ident, country = p["adm1_code"], p["adm0_a3"]
        label = p.get("name_pt") or p["name"]
        names = aliases(p, FIELDS_REGION)
    else:
        ident, country = p["ADM0_A3"], None
        label = p.get("NAME_PT") or p["NAME_EN"]
        names = aliases(p, FIELDS_COUNTRY, ADDITIONAL.get(ident, ()))
    return [ident, country, label, names, geometry(feature["geometry"])]

if __name__ == "__main__":
    if len(sys.argv) != 4:
        raise SystemExit("usage: build_passport_atlas.py countries.geojson states.geojson output-directory")
    countries = [record(f) for f in read(sys.argv[1], EXPECTED[0])]
    ids = {f[0] for f in countries}
    regions = [record(f, True) for f in read(sys.argv[2], EXPECTED[1])]
    if any(r[1] not in ids for r in regions):
        raise ValueError("Missing parent country")
    if any(not f[4] for f in countries + regions):
        raise ValueError("Missing geometry")
    output = pathlib.Path(sys.argv[3])
    output.mkdir(parents=True, exist_ok=True)
    def encode(value):
        return (json.dumps(value, ensure_ascii=False, separators=(",", ":")) + "\n").encode()
    def write(name, value):
        payload = encode(value)
        if len(payload) > 184320:
            raise ValueError(f"Chunk too large: {name}")
        (output / name).write_bytes(payload)
        return name
    def chunks(prefix, rows):
        names, batch = [], []
        for row in sorted(rows):
            if batch and len(encode([*batch, row])) > 184320:
                names.append(write(f"{prefix}-{len(names):02d}.json", batch))
                batch = []
            batch.append(row)
        if batch:
            names.append(write(f"{prefix}-{len(names):02d}.json", batch))
        return names
    metadata = [r[:4] for r in sorted(regions)]
    region_files = {country: chunks(f"region-{country.lower()}", [r for r in regions if r[1] == country])
                    for country in sorted({r[1] for r in regions})}
    write("index.json", {"version": 1, "countries": chunks("country", countries),
                         "regions": metadata, "regionFiles": region_files})
