"""The page's file loader (web/src/files.ts, calls.ts, addons.ts) under Node: *.test.mjs, with the Python
tool tests so that CI runs them too. Node reads TypeScript by itself from 22.18 on."""
import pathlib
import re
import shutil
import subprocess

import pytest

HERE = pathlib.Path(__file__).resolve().parent


def node_version():
    node = shutil.which("node")
    if not node:
        return (0, 0)
    return tuple(int(n) for n in re.findall(r"\d+", subprocess.run([node, "--version"], capture_output=True, text=True).stdout)[:2])


@pytest.mark.skipif(node_version() < (22, 18), reason="needs Node 22.18 or newer")
@pytest.mark.parametrize("name", sorted(p.name for p in HERE.glob("*.test.mjs")))
def test_file_loader(name):
    run = subprocess.run(["node", "--test", str(HERE / name)], capture_output=True, text=True, timeout=300)
    assert run.returncode == 0, run.stdout[-4000:] + run.stderr[-2000:]
