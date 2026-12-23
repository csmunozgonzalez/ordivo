"""Private Ordivo worker. Only per-file fingerprints and bounded labels leave this process."""
import concurrent.futures
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import threading
from index import classify

engine, model = sys.argv[1:3]
local = threading.local()
workers = []

def recognize(path):
    if not hasattr(local, 'proc'):
        local.proc = subprocess.Popen([engine, model], stdin=subprocess.PIPE,
                                      stdout=subprocess.PIPE, text=True)
        workers.append(local.proc)
    with tempfile.NamedTemporaryFile(dir='.') as raw:
        with subprocess.Popen(['/opt/homebrew/bin/ffmpeg', '-nostdin', '-v', 'error',
                               '-protocol_whitelist', 'file', '-f', 'ogg', '-i', str(path),
                               '-ar', '16000', '-ac', '1', '-f', 'f32le', '-'],
                              stdout=subprocess.PIPE, stderr=subprocess.DEVNULL) as ff:
            total = 0
            tokens = []
            previous = b''
            sound = hashlib.sha256()
            try:
                while True:
                    chunk = ff.stdout.read(240000 * 4 - len(previous))
                    if not chunk:
                        break
                    total += len(chunk)
                    sound.update(chunk)
                    wave = previous + chunk
                    raw.seek(0)
                    raw.write(wave)
                    raw.truncate()
                    raw.flush()
                    local.proc.stdin.write(raw.name + '\n')
                    local.proc.stdin.flush()
                    decoded = json.loads(local.proc.stdout.readline())
                    if not isinstance(decoded, list):
                        raise RuntimeError('Voice model unavailable')
                    full = len(wave) == 240000 * 4
                    if previous:
                        tokens.extend(tail)
                    tail = []
                    for frame, token in decoded:
                        point = int(frame) * 1280
                        if previous and point < 8000:
                            continue
                        if full and point >= 232000:
                            tail.append(token)
                        else:
                            tokens.append(token)
                    previous = wave[-64000:]
                if previous:
                    tokens.extend(tail)
            except BaseException:
                ff.kill()
                raise
        if not total:
            return None, 0, '', False
        return sound.hexdigest(), total / 64000, ''.join(tokens).replace('▁', ' ').strip(), ff.returncode == 0

def analyze(job):
    key, name = job
    path = Path(name)
    if path.is_symlink() or not path.is_file():
        raise ValueError('Source unavailable')
    with path.open('rb') as stream:
        sha = hashlib.file_digest(stream,'sha256').hexdigest()
    pcm, seconds, text, valid = recognize(path)
    topic, strong = classify(text, seconds)
    return key, pcm, dict(topic=topic, seconds=round(seconds) or int(seconds>0),
                          strong=strong and valid, digest=sha, duplicate=False)

def main():
    jobs = json.loads(Path('input.json').read_text())
    result = {}
    recordings = set()
    exact = set()
    try:
        with concurrent.futures.ThreadPoolExecutor(max_workers=3) as pool:
            futures = [pool.submit(analyze, job) for job in jobs]
            try:
                for i, future in enumerate(futures, 1):
                    key, pcm, row = future.result()
                    row['duplicate'] = row['digest'] in exact or (pcm is not None and pcm in recordings)
                    exact.add(row['digest'])
                    recordings.add(pcm)
                    result[key] = row
                    Path('progress').write_text(str(i))
            finally:
                for future in futures:
                    future.cancel()
        Path('output.json').write_text(json.dumps(result))
    finally:
        for worker in workers:
            worker.stdin.close()
            worker.wait()

if __name__ == '__main__':
    os.umask(0o077)
    main()
