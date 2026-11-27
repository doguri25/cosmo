"""python3 -m pytest tools/test_serve_web.py"""
import importlib.util
import pathlib

spec = importlib.util.spec_from_file_location("serve_web", pathlib.Path(__file__).with_name("serve_web.py"))
serve_web = importlib.util.module_from_spec(spec)
spec.loader.exec_module(serve_web)


def test_handler_serves_wasm_mime(tmp_path):
    handler = serve_web.make_handler(tmp_path)
    assert handler.extensions_map[".wasm"] == "application/wasm"
