"""Exercise the Mac adapter with a simulated Windows peer, without CATIA."""
import os
from pathlib import Path
import subprocess
import tempfile
import time

with tempfile.TemporaryDirectory() as home:
    root = Path(home) / 'Otriform-CATIA'
    root.mkdir()
    for name, request, result in [
        ('Pieza.CATPart', 'source.CATPart', 'result.stp'),
        ('Ensamble á.CATProduct', 'product.txt', 'result.stp'),
        ('source.step', 'source.stp', 'result.CATPart'),
        ('error.step', 'source.stp', None),
    ]:
        source = root / name
        source.write_bytes(b'input')
        output = root / 'output'
        output.write_bytes(b'old')
        with subprocess.Popen(['scripts/catia-convert', source, output], env=dict(os.environ, HOME=home)) as proc:
            try:
                for _ in range(200):
                    ready = next(root.glob('otriform.*/ready'), None)
                    if ready or proc.poll() is not None:
                        break
                    time.sleep(0.02)
                assert ready
                job = ready.parent
                assert (job / request).read_bytes() == (name.encode() if request == 'product.txt' else b'input')
                if result:
                    (job / result).write_bytes(b'converted')
                (job / ('done' if result else 'error')).touch()
                assert proc.wait(timeout=4) == (0 if result else 1)
                assert output.read_bytes() == (b'converted' if result else b'old')
                assert not job.exists()
            finally:
                if proc.poll() is None:
                    proc.terminate()
