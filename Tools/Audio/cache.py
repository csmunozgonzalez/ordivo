import pathlib,sys,hashlib,concurrent.futures,json,os,struct
root=pathlib.Path(sys.argv[1])
fs=sorted(root.rglob('*.ogg'),key=lambda f:(f.stat().st_size,f.name))
if not fs or len(fs)>10000 or any(f.is_symlink() for f in fs) or len({f.name for f in fs})!=len(fs):
 raise ValueError("Expected up to 10000 uniquely named, regular .ogg files")
def load(f):
 k=hashlib.sha256(f.name.encode()).hexdigest()
 out=pathlib.Path('clips')/k
 try:
  b=out.read_bytes() if out.exists() else f.read_bytes()
  assert len(b)==f.stat().st_size and b[28:36]==b'OpusHead'
  h=hashlib.sha256(b).hexdigest()
  end=b.rfind(b'OggS')
  sec=(struct.unpack_from('<Q',b,end+6)[0]-struct.unpack_from('<H',b,38)[0])/48000
  if not out.exists():
   tmp=out.with_suffix('.part');tmp.write_bytes(b);tmp.rename(out)
  return [f.name,k,h,sec,len(b)]
 except Exception as e:return [f.name,k,None,str(type(e)),0]
with concurrent.futures.ThreadPoolExecutor(12) as pool,open('index.jsonl','a') as w:
 for job in concurrent.futures.as_completed([pool.submit(load,f) for f in fs]):print(json.dumps(job.result()),file=w,flush=True)
