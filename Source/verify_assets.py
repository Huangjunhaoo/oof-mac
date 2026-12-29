from pathlib import Path
import json, plistlib, sys, subprocess, wave
app=Path(sys.argv[1])
r=app/'Contents'/'Resources'
q=plistlib.loads((app/'Contents/Info.plist').read_bytes())
assert q['CFBundleIdentifier']=='local.jiwan.OOF.share.v536' and q['CFBundleShortVersionString']=='0.5.36'
assert 'OOFShareBuild' not in q
sound=['Lion/'+name+'.wav' for name in ['792544_1_16_1742','792544_2_32_1661','792544_3_64_1743','792544_4_16_842','792545_1_16_1547','792545_2_32_1690','792545_3_64_1687']]
sound+=['NativeOdd/%d.wav'%v for v in [17884,17886,17887,381440,381441,381442,381443,381444]]
sound+=['Near.wav','Far.wav']
expected={r/name for name in sound+['OOF.icns','Tones.json','OOF-快速上手.pdf']}
expected.update(app/name for name in ['Contents/Info.plist','Contents/_CodeSignature/CodeResources','Contents/MacOS/OOF'])
asset_names=[v.split("  ",1)[1] for v in Path("resources.sha256").read_text().splitlines()]
files=set()
for p in app.rglob('*'):
    assert not p.is_symlink(),p
    if p.is_dir():continue
    assert p.is_file() and not p.name.startswith('.'),p
    files.add(p)
expected.update(r/name for name in asset_names)
assert files==expected,files^expected
for soundfile in sound:
    with wave.open(str(r/soundfile),'rb') as w:
        assert w.getnchannels()==2 and w.getframerate()==48000 and w.getsampwidth() in (2,3)
        n=w.getnframes()
        pcm=w.readframes(n)
        assert n>9600 and n*2*w.getsampwidth()==len(pcm) and len(set(pcm))>20
bank=json.loads((r/'Tones.json').read_bytes())
def numeric(p):
    return all(map(numeric,p)) if isinstance(p,list) else type(p) is int
assert set(bank)=={'saved','live'} and set(bank['live']) <= {'selected','parameters','routes','resonanceKey'}
key=bank['live']['resonanceKey']
assert isinstance(key,list) and len(key)==2 and 0<=key[0]<=11 and 0<=key[1]<=5
assert numeric(bank['saved']) and all(map(numeric,bank['live'].values()))
assert len(bank['live']['parameters'])==40
def valid_h(t):
    bounds=[(0,9),(0,11),(0,5),(0,100),(1,3),(0,3),(0,4),(0,150),(-2,2)]
    return len(t)==len(bounds) and all(lo<=v<=hi for v,(lo,hi) in zip(t,bounds))
assert valid_h(bank['live']['parameters'][31:]) and len(bank['saved'])==11
assert all(valid_h(row) for row in bank['saved'][10])
assert len(bank['live']['selected'])==11
if 'routes' in bank['live']: assert len(bank['live']['routes'])==11 and all(1<=r<=3 for r in bank['live']['routes'])
model, amount, color = bank['live']['parameters'][26:29]
assert 0<=bank['live']['parameters'][6]<=8 and 0<=bank['live']['parameters'][29]<=100 and 0<=bank['live']['parameters'][30]<=7
assert all(not row or (len(row)==8 and 0<=row[2]<=8 and 0<=row[6]<=100 and 0<=row[7]<8) for row in bank['saved'][5])
assert 0<=model<8 and 0<=amount<=100 and 0<=color<8
assert all(not entry or (len(entry)==7 and 0<=entry[4]<8 and 0<=entry[5]<=100 and 0<=entry[6]<8) for entry in bank['saved'][6])
rows=[row for row in bank['saved'] if row]
assert len(rows)==9 and all(len(row)==10 and all(row[:8]) for row in rows)
exe=app/'Contents/MacOS/OOF'
assert subprocess.check_output(['lipo','-archs',str(exe)]).strip()==b'arm64'
for item in subprocess.check_output(['otool','-L',str(exe)]).decode().splitlines()[1:]:
    assert item.strip().startswith(('/usr/lib/','/System/Library/','@rpath/libswift')),item
for f in files:
    assert b'/Users/' not in f.read_bytes(),f
print('PASS: one arm64 executable,',sum(bool(t) for row in rows for t in row),'numeric tones, 15 stereo recordings, 2 stereo filters and three demo projects')
