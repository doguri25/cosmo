"""Download the CC0 models used from 3dassets.dev into game/assets/thirdparty/ and
write LICENSES.md. Models were chosen with the 3DAssets MCP plugin (search_assets).
Run: python3 tools/assets/fetch_3dassets.py   (needs network access to cdn.3dassets.dev)
"""
import pathlib
import subprocess

ROOT = pathlib.Path(__file__).resolve().parents[2]
OUT = ROOT / "game" / "assets" / "thirdparty"
CACHE = ROOT / "tools" / "assets" / ".cache"
BPY = "/root/tools/bpyenv/bin/python"

MODELS = [
    # name, slug, cdn id, title, used for
    ("crew_lander", "lunar-surface-colony-and-rovers-crew-lander-add08b1e", 18122, "Crew lander with ascent cabin", "탐사정(착륙선) — 모든 행성"),
    ("cruiser_core", "interstellar-fleet-modular-starships-cruiser-core-ad801515", 19147, "Cruiser hull core", "아르카디아호 — 워프 장면"),
    ("colony_overview", "lunar-surface-colony-and-rovers-colony-o-5943a18b-starter-scene", 18148, "Lunar Colony Overview", "노바 테라 중심 기지"),
    ("dome_hab", "lunar-surface-colony-and-rovers-inflatable-dome-habita-f86f5d7b", 18099, "Inflatable dome habitat", "노바 테라 거주 돔"),
    ("cyl_hab", "lunar-surface-colony-and-rovers-rigid-cylinder-habitat-9b2fdbb4", 18101, "Rigid cylinder crew habitat on legs", "노바 테라 거주 모듈"),
    ("radar_dome", "arctic-station-fps-kit-radar-dome-3e793b2d", 28476, "Radar Dome on Drum Base", "노바 테라 관제소"),
    ("beacon", "lunar-surface-colony-and-rovers-approach-light-beacon-20fb9bc6", 18128, "Approach light beacon", "착륙장 유도등"),
    ("rover_long", "lunar-surface-colony-and-rovers-pressurised-long-range-35466e96", 18133, "Pressurised long range rover", "노바 테라 장식"),
    ("astronaut_standing", "solar-system-and-astronauts-astronaut-standing-fc81276d", 39245, "Astronaut Standing", "엘레나 국장 NPC"),
    ("android", "robots-and-drones-kit-humanoid-android-88d6d911", 38978, "Humanoid Android", "빅터 정비장 보조 로봇 NPC"),
    ("quadcopter", "robots-and-drones-kit-quadcopter-camera-16e693ab", 38997, "Quadcopter Camera", "표본 분석소 드론"),
]


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    CACHE.mkdir(parents=True, exist_ok=True)
    pairs = []
    lines = [
        "# Third-party models",
        "",
        "All models below come from [3dassets.dev](https://3dassets.dev) and are dedicated to the public domain",
        "under **CC0 1.0 Universal** (free for any use, no attribution required). Recorded here for provenance.",
        "",
        "| File | Title | Used for | Source |",
        "|---|---|---|---|",
    ]
    for name, slug, cid, title, used in MODELS:
        url = f"https://cdn.3dassets.dev/assets/{cid}/v1/model.glb"
        raw = CACHE / f"{name}.glb"
        dst = OUT / f"{name}.glb"
        if not raw.exists():
            subprocess.run(["curl", "-sSfL", "--retry", "3", "-o", str(raw), url], check=True)
        pairs += [str(raw), str(dst)]
        lines.append(f"| {name}.glb | {title} | {used} | https://3dassets.dev/assets/{slug} (CC0 1.0) |")
    # Godot cannot import KHR_mesh_quantization: re-export through Blender.
    subprocess.run([BPY, str(ROOT / "tools" / "blender" / "normalize_gltf.py"), *pairs], check=True)
    (OUT / "LICENSES.md").write_text("\n".join(lines) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
