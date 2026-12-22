"""Offline, deterministic attribution index; only byte-identical decoded notices share a body."""
from pathlib import Path
import json, os, re, tomllib
root=Path(__file__).resolve().parents[1]
registry=Path(os.environ.get('CARGO_HOME',Path.home()/'.cargo'))/'registry/src'
version=json.loads((root/'AppScope/app.json5').read_text('utf8'))['app']['versionName']
locked=tomllib.loads((root/'native/media-core/Cargo.lock').read_text('utf8'))['package']
parts=[f"""HGhub Harmony {version} — third-party notices
Original application: MIT (see LICENSE).
HPP: PolyForm Noncommercial 1.0.0 (HPP-LICENSE.txt).
Each entry maps its original notice filenames to complete texts below. Identical
texts share one reference. Different authors, copyright years or terms are retained.
Platform-specific packages in Cargo.lock may not be used on every platform.
"""]
inventory=[]
bodies={}
sources=[]
def reference(path):
    text=path.read_text('utf8',errors='strict')
    key=bodies.setdefault(text,f'L{len(bodies)+1:04d}')
    sources.append((path,key))
    return key
for package in locked:
    if 'source' not in package: continue
    name,ver=package['name'],package['version']
    candidates=sorted(registry.glob(f'*/{name}-{ver}'))
    if not candidates: continue
    folder=candidates[0]
    meta=tomllib.loads((folder/'Cargo.toml').read_text('utf8'))['package']
    texts=sorted(f for f in folder.iterdir() if f.is_file() and re.match(r'^(LICENSE|COPYING|NOTICE|COPYRIGHT)([._-].*)?$',f.name,re.I))
    if meta.get('license-file'):
        file=folder/meta['license-file']
        if file.is_file() and file not in texts: texts.append(file)
    refs={f.name:reference(f) for f in texts}
    license=meta.get('license','SEE LICENSE')
    inventory.append(dict(name=name,version=ver,license=license,noticeFiles=list(refs),noticeRefs=refs))
    parts.append(f'{name} {ver} | {license} | '+', '.join(f'{n}: {r}' for n,r in refs.items()))
vdir=root/'native/vendor/xray-rust'
parts.append("\nXray-rust 0.12.0 (MPL-2.0), https://github.com/aimalygin/xray-rust commit 8a12e82424c32413f3d5722c5d69b59f678f99c2. Source included under native/vendor/xray-rust in the matching HGhub source archive. Changes: OHOS socket field types, Windows no-TUN feature guards, reduced workspace.")
for f in [vdir/'LICENSE',vdir/'THIRD_PARTY_NOTICES.md',*sorted((vdir/'vendor').glob('*/LICENSE*')),
          root/'native/vendor/rquickjs-sys/LICENSE',root/'native/vendor/rquickjs-sys/quickjs/LICENSE',root/'LICENSE']:
    if f.is_file(): parts.append(f'{f.relative_to(root).as_posix()}: {reference(f)}')
for body,ref in bodies.items():
    parts.extend([f'\n======== {ref} ========',body])
doc='\n'.join(parts)
index={v:k for k,v in bodies.items()}
assert all(index[key]==f.read_text('utf8') and f'======== {key} ========\n'+index[key] in doc for f,key in sources)
out=root/'entry/src/main/resources/rawfile/THIRD-PARTY-LICENSES.txt'
out.write_bytes(doc.encode())
(root/'third-party/rust-dependencies.json').write_text(json.dumps(inventory,ensure_ascii=False,indent=2),'utf8')
print(len(inventory),'packages;',len(sources),'files;',len(bodies),'unique texts;',out.stat().st_size,'bytes')
