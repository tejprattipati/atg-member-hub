import datetime, json, time, urllib.request, xml.etree.ElementTree as ET
from pathlib import Path

def fetch(url):
    for attempt in range(3):
        try:
            req=urllib.request.Request(url,headers={'User-Agent':'Mozilla/5.0 ATG Member Hub'})
            with urllib.request.urlopen(req,timeout=60) as response: return response.read()
        except Exception:
            if attempt==2: raise
            time.sleep(3)

path=Path('data/rates.json')
old=json.loads(path.read_text()) if path.exists() else {'series':{'SOFR':[],'DGS10':[]}}
series={key:{x['date']:x['value'] for x in old.get('series',{}).get(key,[])} for key in ('SOFR','DGS10')}
try:
    feed=json.loads(fetch('https://markets.newyorkfed.org/api/rates/secured/sofr/last/500.json'))
    for entry in feed.get('refRates',[]):
        if entry.get('effectiveDate') and entry.get('percentRate') is not None:
            series['SOFR'][entry['effectiveDate']]=float(entry['percentRate'])
except Exception as exc: print('SOFR feed unavailable:',exc)
now=datetime.datetime.now(datetime.timezone.utc)
for year in (now.year-1,now.year):
    try:
        url='https://home.treasury.gov/resource-center/data-chart-center/interest-rates/pages/xml?data=daily_treasury_yield_curve&field_tdr_date_value='+str(year)
        root=ET.fromstring(fetch(url))
        ns={'m':'http://schemas.microsoft.com/ado/2007/08/dataservices/metadata','d':'http://schemas.microsoft.com/ado/2007/08/dataservices'}
        for props in root.findall('.//m:properties',ns):
            date=props.findtext('d:NEW_DATE',namespaces=ns)
            val=props.findtext('d:BC_10YEAR',namespaces=ns)
            if date and val: series['DGS10'][date[:10]]=float(val)
    except Exception as exc: print('Treasury feed unavailable for',year,':',exc)
if not all(series.values()): raise SystemExit('A required source is unavailable; preserving prior history')
output={'sources':{'SOFR':'Federal Reserve Bank of New York','DGS10':'U.S. Treasury'},'updated_at':now.isoformat(),'series':{key:[{'date':date,'value':value} for date,value in sorted(values.items())] for key,values in series.items()}}
path.parent.mkdir(parents=True,exist_ok=True)
path.write_text(json.dumps(output,separators=(',',':'))+'\n')
print('Updated observations:',*(key+':'+str(len(value)) for key,value in output['series'].items()))
