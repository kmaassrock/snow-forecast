#!/usr/bin/env python3
"""Writes powder.json, dry.json, rain.json, offline.json and partial.json. Run from this folder: python3 make-fixtures.py
Everything here is made-up, seeded weather for previews, screenshots and tests. None of it is a recording or a real forecast.
Dates are written for DAY and moved by whole days when loaded. "@ago:40" becomes the time 40 minutes ago, "@in:300" 5 hours from now."""
import json, math, os, random, struct, zlib, base64, datetime as dt

HERE = os.path.dirname(os.path.abspath(__file__))
RESORTS = json.load(open(os.path.join(HERE, '..', 'BundledData', 'catalog.json')))['resorts']
DAY = '2026-12-23'
PAST, HOURS = 3, 432
day = lambda k: (dt.date.fromisoformat(DAY) + dt.timedelta(k)).isoformat()
r1, r2 = (lambda x: round(x, 1)), (lambda x: round(x, 2))
REACH = {'ncep_hrrr_conus': 132, 'ncep_nbm_conus': 348, 'ecmwf_ifs': 432, 'gfs_global': 432, 'gem_seamless': 318, 'icon_seamless': 258,
         'ukmo_seamless': 246, 'ecmwf_aifs025_single': 432, 'ncep_aigfs025': 432}

# (center, half-width, both in days from today's midnight; mm of water; degrees C added; mph added)
SCENES = {
    'powder': dict(storms=[(-0.75, .55, 13, 1, 8), (0.45, .2, 2, 0, 4), (2.6, .8, 30, 1.5, 16), (6.6, .6, 15, 0, 8), (10.5, .9, 20, 1, 10)], temp=-9, fl=1500, wind=12),
    'dry': dict(storms=[(4.4, .3, 1.2, 0, 4), (9.5, .5, 3, 0, 6)], temp=-3, fl=2700, wind=6),
    'rain': dict(storms=[(0.9, .5, 12, 6, 20), (1.9, .6, 24, 8.5, 26), (3.1, .5, 14, 1, 14), (8.2, .6, 12, 2, 10)], temp=-5, fl=2100, wind=14),
}

def weather(name, rng):
    s, rows = SCENES[name], {k: [] for k in ('t', 'p', 't7', 'fl', 'cloud', 'wind', 'gust', 'dir', 'rh')}
    for i in range(HOURS):
        x = i / 24 - PAST
        bumps = [(math.exp(-((x - c) / w) ** 2), mm, warm, blow, w) for c, w, mm, warm, blow in s['storms']]
        wet = sum(b * mm / (w * 24 * math.sqrt(math.pi)) for b, mm, _, _, w in bumps)
        near, warm, blow = max(b[0] for b in bumps), sum(b[0] * b[2] for b in bumps), sum(b[0] * b[3] for b in bumps)
        sun = math.cos((i % 24 - 14) / 24 * 2 * math.pi)
        t = s['temp'] + warm + sun * (4.5 - 3 * near) + rng.gauss(0, .3)
        wind = max(1, s['wind'] + blow + 2 * sun + rng.gauss(0, 1.2))
        rows['t'].append(r1(t)); rows['p'].append(r2(wet * rng.uniform(.6, 1.4)) if wet > .04 else 0)
        rows['t7'].append(r1(t - 1.5)); rows['fl'].append(round(max(0, s['fl'] + 160 * (t - s['temp']))))
        rows['cloud'].append(round(min(100, max(0, 12 + 95 * near + rng.gauss(0, 6))))); rows['rh'].append(round(min(99, 48 + 45 * near)))
        rows['wind'].append(r1(wind)); rows['gust'].append(r1(wind * 1.75 + rng.uniform(0, 4))); rows['dir'].append(round(250 + 45 * math.sin(x * 1.3)) % 360)
    spread = lambda k, lo, hi: r2(math.exp(rng.gauss(0, lo + (hi - lo) * max(0, k - PAST) / 15)))
    models = {m: dict(reach=n, warm=r1(rng.gauss(0, .5)), water=[spread(k, .12, .4) for k in range(19)], runs=[spread(3, .1, .1), spread(3, .2, .2)]) for m, n in REACH.items()}
    members = {m: [[spread(k, .2, .75) for k in range(19)] for _ in range(n)] for m, n in (('ncep_gefs_seamless', 31), ('ecmwf_ifs025_ensemble', 51))}
    return dict(rows=rows, models=models, members=members)

def ratio(t, wind):
    slr = min(18, max(4, 12 + (271.16 - (t + 273.15))))
    return slr * max(.75, 1 - (wind - 15) * .01) if wind > 15 else slr
def snow_of(rows, i):  # inches in one hour at mid-mountain, close to what the app's own engine makes of the same rows
    t = rows['t'][i]
    return rows['p'][i] * min(1, max(0, (1.8 - t) / 2)) / 25.4 * ratio(t, rows['wind'][i]) * .9
def total(rows, a, b): return sum(snow_of(rows, i) for i in range(max(0, a), min(HOURS, b)))
at = lambda k, h: (k + PAST) * 24 + h + 1  # rows up to and including hour h of day k

def scale(r):
    if r['id'] in ('purgatory', 'wolf-creek', 'alta', 'vail'): return {'purgatory': 1, 'wolf-creek': 1.35, 'alta': 1.2, 'vail': .85}[r['id']]
    wave = .75 + .45 * math.sin(r['lon'] / 4.1) * math.cos(r['lat'] / 2.3)
    return r2(max(.1, wave * random.Random(r['id']).uniform(.7, 1.3)))

def upcoming(rows, name):
    out, stations, base = {}, {}, {'powder': (62, 158, 118), 'dry': (24, 61, 71), 'rain': (38, 97, 92)}[name]
    NOON = at(0, 12)
    for r in RESORTS:
        k, days = scale(r), []
        for d in range(7):
            n, l = k * total(rows, at(d - 1, 16), at(d, 9)), k * total(rows, at(d, 9), at(d, 16))
            fell = k * total(rows, at(-1, 16), NOON) if d == 0 else 0
            hs = [i for i in range(at(d - 1, 16), at(d, 16)) if rows['p'][i] > .05]
            t = sum(ratio(rows['t'][i], rows['wind'][i]) for i in hs) / len(hs) if hs else None
            days.append(dict(date=day(d), snow=r1(max(0, n + l - fell)), q=None if n + l < .5 else 't-wet' if t < 8 else 't-med' if t < 11.5 else 't-light' if t < 15 else 't-dry',
                             n=r1(n), l=r1(l), g=round(max(rows['gust'][at(d, 9):at(d, 16)])), **({'fell': r1(fell)} if fell >= .1 else {})))
        hrs = [r2(k * snow_of(rows, i)) for i in range(NOON, NOON + 36)]
        e = dict(days=days, next7=r1(sum(x['snow'] for x in days)), next24=r1(k * total(rows, NOON, NOON + 24)), tomorrowBy9=days[1]['n'], todayStr=DAY)
        if sum(hrs) >= .1: e['hrs'] = {'from': f'{DAY}T12:00', 'snow': hrs}
        g24, g48 = (round(k * total(rows, NOON - h, NOON)) for h in (24, 48))
        night = dict(inches=round(k * total(rows, at(-1, 16), at(0, 9))), start=f'{day(-1)}T16:00', done=True, asOf=f'{DAY}T09:00')
        numbers = dict(g24=g24, g48=g48, g7=g48 + round(5 * k), night=night, season=round(base[1] * k), depth=round(base[0] * k ** .5), pctNormal=round(base[2] * (.8 + .2 * k)))
        for s in r['stations'] + (r.get('alts') or []): stations[s['id']] = numbers
        src = r['stations'][0]['name'] + ' station' if r['stations'] else 'Model estimate'
        est = {} if r['stations'] else {'est': True}
        e.update({f: dict(inches=numbers[n], source=src, **est) for f, n in (('recent24', 'g24'), ('recent48', 'g48'), ('recent7', 'g7'))})
        if r['stations']: e.update(overnight=dict(night, source=src), season=dict(inches=numbers['season'], source=src), depth=dict(inches=numbers['depth'], source=src), pctNormal=numbers['pctNormal'])
        out[r['id']] = e
    return dict(generated='@ago:40', resorts=out, stations=stations)

def reports(up):
    ids = {'wolf-creek': 'https://wolfcreekski.com/', 'snowbird': 'https://www.snowbird.com/', 'alta': 'https://www.alta.com/', 'mammoth-mountain': 'https://www.mammothmountain.com/'}
    return dict(generated='@ago:40', resorts={i: dict(new24=u['recent24']['inches'] + 1, new48=u['recent48']['inches'] + 1, season=u['season']['inches'] + 12, baseDepth=u['depth']['inches'],
                pctOpen=96, liftsOpen=9, source=s, reportedAt='@ago:300', fetchedAt='@ago:70') for i, s in ids.items() for u in [up['resorts'][i]]})

def roads(name):
    status = {'powder': ('Chains or snow tires required', 2, 'Snow-packed near the summit'), 'dry': ('Open', 0, None), 'rain': ('Wet, watch for rockfall', 1, 'Standing water in places')}[name]
    def row(road, where): return dict(road=road, status=status[0], severity=status[1], at='@ago:55', checked='@ago:40', source='Sample road feed', url='https://example.com/', **({'where': where} if where else {}), **({'detail': status[2]} if status[2] else {}))
    return dict(generated='@ago:40', mountains={'purgatory': [row('US-550', 'Coal Bank Pass'), row('US-160', None)], 'alta': [row('SR-210 Little Cottonwood', 'the mouth')], 'mammoth-mountain': [row('SR-203', None)]})

def trend(rows):
    out = {}
    for i in ('purgatory', 'wolf-creek', 'alta', 'vail'):
        r = next(x for x in RESORTS if x['id'] == i)
        for s in r['stations'][:1]:
            out[s['id']] = {day(d): [[day(made), r1(sum(rows['p'][at(d - 1, 16):at(d, 16)]) * scale(r) * (1 + .12 * (made - 0)))] for made in range(-4, 1)] for d in range(0, 9)}
    return dict(updated='@ago:180', stations=out)

def alert(event, severity, a, b, what):
    return dict(properties=dict(id=event, event=event, status='Actual', messageType='Alert', severity=severity, onset=a, ends=b, expires=b, headline=f'{event} (sample text)',
                description=f'* WHAT...{what}\n\n* WHERE...Elevations above 9,000\nfeet.\n\n* IMPACTS...Travel could be very difficult.', instruction='Check road conditions before you leave.', senderName='NWS Sample Office', references=[]))
ALERTS = {'powder': [alert('Winter Storm Warning', 'Severe', '@in:900', '@in:4200', 'Heavy snow expected. Total accumulations\nof 10 to 18 inches.'), alert('Wind Advisory', 'Moderate', '@ago:120', '@in:1500', 'West winds 25 to 35 mph.')],
          'dry': [], 'rain': [alert('High Wind Warning', 'Severe', '@ago:60', '@in:1800', 'South winds 40 to 50 mph with gusts\nup to 75 mph.'), alert('Winter Weather Advisory', 'Moderate', '@in:600', '@in:2400', 'Rain changing to wet snow.')]}
STORY = {'powder': ('Heavy snow returns within three days, with the most at pass level.', 'Cold northwest flow follows the front, so snow turns light and dry.'),
         'dry': ('High pressure holds. Dry with light winds through the weekend.', 'A weak wave may bring flurries early next week.'),
         'rain': ('Mild, wet storm arrives tonight. Rain reaches mid-mountain before colder air returns.', 'Snow levels fall quickly behind the front, with several inches possible.')}
def afd(name):
    a, b = STORY[name]
    return f'''000\nFXUS65 KXXX 232011\nAFDXXX\n\nArea Forecast Discussion\nNational Weather Service Sample Town CO\n111 PM MST Wed Dec 23 2026\n\n.KEY MESSAGES...\n\n- {a}\n\n- {b}\n\n&&\n
.SHORT TERM /Tonight through Friday/...\nIssued at 110 PM MST Wed Dec 23 2026\n\nThis is sample text for previews, not a real forecast. {a}\n\n&&\n
.LONG TERM /Saturday through Wednesday/...\nIssued at 110 PM MST Wed Dec 23 2026\n\n{b}\nConfidence is low past day 7.\n\n&&\n\n.AVIATION...\nVFR.\n\n&&\n
.XXX WATCHES/WARNINGS/ADVISORIES...\nCO...{'None.' if name == 'dry' else ALERTS[name][0]['properties']['event'] + ' in effect.'}\n&&\n\n$$\nABC\n'''

def avalanche(name):
    level, color = {'powder': (4, '#ed1c24'), 'dry': (2, '#fff200'), 'rain': (3, '#f7941e')}[name]
    return dict(features=[dict(geometry=dict(type='Polygon', coordinates=[[[-180, -80], [180, -80], [180, 80], [-180, 80], [-180, -80]]]),
                properties=dict(name='Sample Zone', center='Sample Avalanche Center', danger_level=level, off_season=False, color=color, link='https://avalanche.org/',
                travel_advice='<p><strong>Sample advice.</strong> Avoid slopes steeper than 30&deg;.</p><ul><li>Look for <em>recent slides</em></li><li>Check the full forecast</li></ul>'))])

def station(rows, up):
    snow = lambda d: r1(total(rows, at(d - 1, 23), at(d, 23)))
    depth, curve = float(up['resorts']['purgatory']['depth']['inches']), []
    for i in range(at(0, 12) - 73, at(0, 12)):  # the last 72 hours, settling a little between storms
        curve.append(r1(depth - total(rows, i, at(0, 12)) + .012 * (at(0, 12) - i)))
    past = {'powder': [0, 3, 6, 1, 0, 0, 2, 5, 9, 2, 0, 0], 'dry': [0, 0, 2, 0, 0, 0, 0, 0, 1, 0, 0, 0], 'rain': [0, 1, 4, 0, 0, 0, 0, 3, 5, 0, 0, 0]}
    return dict(curve=curve, past=past[SCENE] + [round(snow(d)) for d in (-3, -2, -1)], season=up['resorts']['purgatory']['season']['inches'], pctNormal=up['resorts']['purgatory']['pctNormal'],
                tempF=round(rows['t'][at(0, 11)] * 9 / 5 + 32))

def tile():  # one 256 px radar picture: a soft blue cell that fades out before the edges, so tiles meet cleanly
    raw = b''
    for y in range(256):
        raw += b'\0'
        for x in range(256):
            v = max(0, math.sin(math.pi * x / 255) * math.sin(math.pi * y / 255) - .35 + .12 * math.sin(x / 19) * math.cos(y / 23))
            raw += bytes((60, 130, 235, min(210, int(v * 320)) // 14 * 14))
    chunk = lambda t, d: struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d))
    return 'data:image/png;base64,' + base64.b64encode(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', 256, 256, 8, 6, 0, 0, 0)) + chunk(b'IDAT', zlib.compress(raw, 9)) + chunk(b'IEND', b'')).decode()

def write(name, value):
    with open(os.path.join(HERE, name + '.json'), 'w') as f: json.dump(value, f, separators=(',', ':'), ensure_ascii=False); f.write('\n')
    print(name, os.path.getsize(os.path.join(HERE, name + '.json')) // 1024, 'KB')

NOTE = 'Made-up weather for previews and tests, written by make-fixtures.py. Not a recording or a real forecast.'
for SCENE in SCENES:
    w = weather(SCENE, random.Random(SCENE))
    up = upcoming(w['rows'], SCENE)
    write(SCENE, dict(note=NOTE, day=DAY, scale={r['id']: scale(r) for r in RESORTS}, weather=w, station=station(w['rows'], up), radarTile=tile(),
                      feeds={'data/upcoming.json': up, 'data/reports.json': reports(up), 'data/roads.json': roads(SCENE), 'data/forecast-trend.json': trend(w['rows'])},
                      alerts=dict(features=ALERTS[SCENE]), discussion=afd(SCENE), avalanche=avalanche(SCENE)))
write('offline', dict(note=NOTE + ' The powder scene, saved 5 hours ago, with no connection.', scene='powder', connection='offline'))
write('partial', dict(note=NOTE + ' The powder scene with ECMWF, GFS and the likely range missing.', scene='powder', connection='partial'))
