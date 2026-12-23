import sys,os,struct,hashlib,subprocess,json,time,ctypes as c,concurrent.futures,threading,unicodedata,re,collections
from pathlib import Path
lib=c.CDLL('/opt/homebrew/lib/libopus.dylib')
lib.opus_decoder_create.restype=c.c_void_p
lib.opus_decoder_destroy.argtypes=[c.c_void_p]
lib.opus_decode_float.argtypes=[c.c_void_p,c.c_char_p,c.c_int,c.c_void_p,c.c_int,c.c_int]
def pcm(k):
 b=Path('clips/'+k).read_bytes()
 if b[37]!=1:raise ValueError('channels')
 skip=round(struct.unpack_from('<H',b,38)[0]/3)
 p=0;buf=b'';data=bytearray();samples=(c.c_float*1920)();err=c.c_int()
 d=lib.opus_decoder_create(16000,1,c.byref(err))
 if not d:raise ValueError('opus')
 try:
  while p<len(b):
   assert b[p:p+4]==b'OggS'
   end=struct.unpack_from('<Q',b,p+6)[0]//3
   n=b[p+26];segs=b[p+27:p+27+n];p+=27+n
   for l in segs:
    buf+=b[p:p+l];p+=l
    if l<255:
     if buf and not buf.startswith((b'OpusTags',b'OpusHead')):
      r=lib.opus_decode_float(d,buf,len(buf),samples,1920,0)
      if r<0:raise ValueError('decode')
      data.extend(c.string_at(samples,r*4))
     buf=b''
  return bytes(data[skip*4:end*4])
 finally:lib.opus_decoder_destroy(d)
def text(tokens):
 return ''.join(tokens).replace('▁',' ').strip()
local=threading.local()
def work(group):
 try:
  if not hasattr(local,'proc'):
   local.proc=subprocess.Popen(['./engine',sys.argv[1]],stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True)
   local.path=Path('tmp-'+str(threading.get_ident())+'.raw')
  records=[];signal=b''
  for name,k,h,sec,size in group:
   wave=pcm(k)
   if not wave:raise ValueError('empty')
   start=len(signal)//4
   signal+=wave
   records.append((k,start,len(signal)//4,hashlib.sha256(wave).hexdigest()))
   if len(group)>1:signal+=bytes(9600*4)
  decoded=[]
  for pos in range(0,len(signal)//4,224000):
   if pos and pos+16000>=len(signal)//4:break
   local.path.write_bytes(signal[pos*4:(pos+240000)*4])
   local.proc.stdin.write(str(local.path)+'\n');local.proc.stdin.flush()
   output=json.loads(local.proc.stdout.readline())
   for i,token in output:
    point=int(i)*1280+pos
    if pos and point<pos+8000:continue
    if pos+240000<len(signal)//4 and point>=pos+232000:continue
    decoded.append((point,token))
  for k,start,end,ph in records:
   t=text([v for i,v in decoded if start<=i<end+2400])
   out=Path('speech')/k
   temp=out.with_suffix('.tmp');temp.write_text(json.dumps([ph,t],ensure_ascii=False));temp.rename(out)
 except Exception as e:
  print(type(e).__name__,str(e)[:55],flush=True)
  if len(group)>1:
   for r in group:work([r])
def main():
 Path('speech').mkdir(exist_ok=True)
 seen=set()
 with concurrent.futures.ThreadPoolExecutor(int(sys.argv[2])) as pool:
  jobs=[]
  with open('index.jsonl') as index:
   rows={}
   for l in index:
    if not l.endswith('\n'):continue
    r=json.loads(l);rows[r[1]]=r
   group=[];size=0
   for k,r in rows.items():
    if k in seen or not r[2] or (Path('speech')/k).exists():continue
    if group:
     jobs.append(pool.submit(work,group));group=[];size=0
    seen.add(k);group.append(r);size+=r[3]+0.6
   if group:jobs.append(pool.submit(work,group))
  for job in jobs:job.result()
if __name__=='__main__':main()
