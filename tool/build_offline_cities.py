#!/usr/bin/env python3
"""Transform the official GeoNames cities5000 dump into offline prefix shards.
No network, no personal data, no automatic runtime updates.
Usage: python3 tool/build_offline_cities.py ZIP COUNTRY_INFO ADMIN1 OUTPUT_DIR
"""
import collections
import gzip
import hashlib
import json
import math
import sys
import unicodedata
import zipfile
from pathlib import Path

def normalized(value):
    return ''.join(c for c in unicodedata.normalize("NFKD", value.lower())
                   if not unicodedata.combining(c)).strip()

def shard(value):
    key = normalized(value)[:1]
    return key if key and 'a' <= key <= 'z' else '_'

def safe(value):
    return ' '.join(value.split()).replace('\t', ' ').strip()

def main():
    archive, country_path, admin_path, out = map(Path, sys.argv[1:])
    countries = {}
    for line in country_path.read_text().splitlines():
        if not line or line.startswith('#'):
            continue
        columns = line.split('\t')
        if len(columns) > 4:
            countries[columns[0]] = safe(columns[4])
    regions = {}
    for line in admin_path.read_text().splitlines():
        columns = line.split('\t')
        if len(columns) >= 2:
            regions[columns[0]] = safe(columns[1])
    rows = collections.defaultdict(list)
    count = 0
    with zipfile.ZipFile(archive) as z:
        with z.open('cities5000.txt') as file:
            for raw in file:
                p = raw.decode('utf-8').rstrip('\r\n').split('\t')
                if len(p) != 19 or p[6] != 'P':
                    continue
                geoid, name, ascii_name = p[0], safe(p[1]), safe(p[2])
                if not geoid.isdigit() or not name or not ascii_name or len(name) > 120:
                    continue
                lat, lon = float(p[4]), float(p[5])
                if not (math.isfinite(lat) and math.isfinite(lon) and -90 <= lat <= 90 and -180 <= lon <= 180):
                    continue
                code = p[8]
                country = countries.get(code, code)
                admin = regions.get(code + '.' + p[10], '')
                population = int(p[14] or '0')
                # Stable external ID, names, geographic coordinates, display
                # disambiguators and ranking. Do not include addresses or POIs.
                line = '\t'.join((geoid, name, ascii_name, p[4], p[5], code, country, admin, str(population)))
                for key in sorted({shard(name), shard(ascii_name)}):
                    rows[key].append(line)
                count += 1
    out.mkdir(parents=True, exist_ok=True)
    for key in 'abcdefghijklmnopqrstuvwxyz_':
        data = ('\n'.join(sorted(rows[key]))+'\n').encode()
        (out/f'cities_{key}.tsv.gz').write_bytes(gzip.compress(data,compresslevel=9,mtime=0))
    meta = {
        'source': 'GeoNames cities5000, countryInfo, admin1CodesASCII',
        'license': 'CC BY 4.0',
        'download_urls': ['https://download.geonames.org/export/dump/'+name for name in
                          ('cities5000.zip','countryInfo.txt','admin1CodesASCII.txt')],
        'inputs_sha256': {p.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in
                          (archive,country_path,admin_path)},
        'city_count': count,
        'shards': {p.name: {'bytes': p.stat().st_size, 'sha256': hashlib.sha256(p.read_bytes()).hexdigest()}
                   for p in sorted(out.glob('cities_*.tsv.gz'))},
    }
    (out/'manifest.json').write_text(json.dumps(meta,indent=2,ensure_ascii=False)+'\n')
    print(count, 'cities;', sum(v['bytes'] for v in meta['shards'].values()), 'compressed bytes')
    if count < 40000 or count > 120000:
        raise ValueError('Unexpected GeoNames extract size')
if __name__ == '__main__':
    main()
