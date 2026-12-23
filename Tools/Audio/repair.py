from pathlib import Path
import json,subprocess,hashlib,sys
from transcribe import text
def repair():
 rows={r[1]:r for r in map(json.loads,open('index.jsonl'))}
 Path('recovered').mkdir(exist_ok=True)
 for k,r in rows.items():
    if r[2] and 0<r[3]<3600 and Path('speech',k).exists():continue
    if not r[2]:raise ValueError("Unavailable audio")
    wave=subprocess.check_output(['ffmpeg','-v','error','-i','clips/'+k,'-ar','16000','-ac','1','-f','f32le','-'])
    if not wave:raise ValueError('empty')
    ph=hashlib.sha256(wave).hexdigest()
    r[3]=len(wave)/64000
    Path('recovered',k).touch()
    with subprocess.Popen(['./engine',sys.argv[1]],stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True) as proc:
        tokens=[]
        for pos in range(0,len(wave),960000):
            Path('recovery.raw').write_bytes(wave[pos:pos+960000])
            proc.stdin.write('recovery.raw\n');proc.stdin.flush()
            tokens.extend(t for i,t in json.loads(proc.stdout.readline()))
        proc.stdin.close()
        Path('speech',k).write_text(json.dumps([ph,text(tokens)]))
    with open('index.jsonl','a') as w:print(json.dumps(r),file=w)
if __name__=='__main__':repair()
