#!/usr/bin/env python3
"""Write plans.json: the messages that tools/beam_upload.py would send.

The Swift tests compare the app's messages with these. The "JPEGs" are made-up
bytes, because only the packets matter here. Run from the repository's root:

    python3 app/LapelKit/Tests/LapelKitTests/Fixtures/make_fixtures.py
"""

import json
import sys
from pathlib import Path

here = Path(__file__).resolve().parent
sys.path.insert(0, str(here.parents[4] / "tools"))
import beam_upload as tool  # noqa: E402


def fake(size, seed):
    return bytes((i * 31 + seed + i // 251) % 256 for i in range(size))


cases = {
    "image": (False, [(fake(4199, 1), 0)], 0x7E570001),
    "wholeSegments": (False, [(fake(8192, 2), 0)], 0x7E570002),
    "gif": (True, [(fake(4097, 3), 100), (fake(100, 4), 1000), (fake(101, 5), 25)], 0x7E570003),
}
out = {}
for name, (is_gif, frames, content_id) in cases.items():
    steps = tool.build_plan(is_gif, frames, content_id, 4096, 0)
    out[name] = {
        "id": content_id,
        "frames": [{"hex": j.hex(), "ms": ms} for j, ms in frames],
        "steps": [f"{s.op} {s.char} {s.delay_ms} {s.data.hex()}".strip() for s in steps],
    }
(here / "plans.json").write_text(json.dumps(out, indent=0) + "\n")
