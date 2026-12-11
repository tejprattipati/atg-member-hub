import csv, datetime, io, json, urllib.request
from pathlib import Path
url = 'https://fred.stlouisfed.org/graph/fredgraph.csv?id=SOFR,DGS10&cosd=2018-04-01'
request = urllib.request.Request(url, headers={'User-Agent':'ATG-Member-Hub/1.0'})
with urllib.request.urlopen(request, timeout=45) as response:
    rows = list(csv.DictReader(io.TextIOWrapper(response, encoding='utf-8')))
series = {'SOFR': [], 'DGS10': []}
for row in rows:
    date = row.get('observation_date') or row.get('DATE')
    if not date: continue
    for key in series:
        raw = row.get(key, '')
        if raw and raw != '.':
            try: series[key].append({'date': date, 'value': float(raw)})
            except ValueError: pass
if not all(series.values()): raise SystemExit('FRED data missing; preserve previous data')
output = {'source':'Federal Reserve Bank of St. Louis FRED', 'updated_at':datetime.datetime.now(datetime.timezone.utc).isoformat(), 'series':series}
path=Path('data/rates.json'); path.parent.mkdir(parents=True, exist_ok=True)
path.write_text(json.dumps(output,separators=(',',':'))+'\n')
