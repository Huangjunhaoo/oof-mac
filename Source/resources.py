"""Extract only the 20 listed data files from OOF! 0.5.36 build 145, never code."""
from pathlib import Path
import hashlib
import sys
import zipfile

def copy_resources(archive, dest):
    prefix = 'OOF-0.5.36/OOF!.app/Contents/Resources/'
    manifest = Path(__file__).with_name('resources.sha256').read_text(encoding='utf-8')
    requested = {name: sha for sha, name in (line.split('  ', 1) for line in manifest.splitlines())}
    if len(requested) != 20:
        raise ValueError('Incomplete resource manifest')
    with zipfile.ZipFile(archive) as z:
        for item in z.infolist():
            key = item.filename
            if not item.flag_bits & 0x800:
                # ditto can omit the UTF-8 flag on Chinese filenames.
                key = key.encode('cp437').decode('utf-8', 'replace')
            if not key.startswith(prefix):
                continue
            name = key[len(prefix):]
            if name not in requested:
                continue
            path = Path(name)
            if path.is_absolute() or '..' in path.parts or item.file_size > 12 * 1024 * 1024:
                raise ValueError('Bad resource: '+name)
            data = z.read(item)
            if hashlib.sha256(data).hexdigest() != requested.pop(name):
                raise ValueError('Mismatched resource: '+name)
            target = dest / path
            target.parent.mkdir(parents=True, exist_ok=True)
            with target.open('xb') as output:
                output.write(data)
    if requested:
        raise ValueError('Use OOF-0.5.36.zip from Releases. Missing: '+', '.join(requested))

if __name__ == '__main__':
    copy_resources(Path(sys.argv[1]), Path(sys.argv[2]))
